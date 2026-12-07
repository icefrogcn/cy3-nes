#cython:language_level=3
#cython: language=c++
# distutils: libraries = dsound ole32 user32

from libc.stdlib cimport malloc, free
from libc.string cimport memcpy, memset
from libc.math cimport sin, M_PI

m_SampleRate.Rate = 22050
m_SampleRate.Bits = 8

cdef void ReleaseDSound():
    """真正释放 DirectSound 对象（仅在初始化失败时使用）。"""
    global m_lpDSStream, m_lpDSPrimary, m_lpDS

    if m_lpDSStream != NULL:
        m_lpDSStream.Stop()
        m_lpDSStream.Release()
        m_lpDSStream = NULL
    if m_lpDSPrimary != NULL:
        m_lpDSPrimary.Release()
        m_lpDSPrimary = NULL
    if m_lpDS != NULL:
        m_lpDS.Release()
        m_lpDS = NULL
    (&m_dwDSLastBlock)[0] = 0


cdef void StopDSound():
    """停流并清空缓冲内容；保留对象供下一局复用。

    不能把整个 DirectSound 对象 Release 后重建：第二次创建的对象虽然成功，
    但实际不出声，而且重新 SetCooperativeLevel 还会拿到失效 HWND 报错。
    """
    cdef void* p1 = NULL
    cdef void* p2 = NULL
    cdef DWORD b1 = 0
    cdef DWORD b2 = 0

    if m_lpDSStream != NULL:
        m_lpDSStream.Stop()
        if m_lpDSStream.Lock(0, m_dwDSBufferSize, &p1, &b1, &p2, &b2, 0) == 0:
            if p1 != NULL and b1 > 0:
                memset(p1, 0, b1)
            if p2 != NULL and b2 > 0:
                memset(p2, 0, b2)
            m_lpDSStream.Unlock(p1, b1, p2, b2)
    (&m_dwDSLastBlock)[0] = 0


cdef void InitialDSound():
    cdef DSBUFFERDESC dsbdesc
    cdef HWND hwnd

    # DirectSound 对象整个进程只创建一次，后续游戏复用同一对象
    if m_lpDS != NULL and m_lpDSPrimary != NULL:
        StopDSound()
        return

    # 首次初始化时前台窗口就是选择窗口，句柄有效；加控制台/桌面兜底
    hwnd = GetForegroundWindow()
    if hwnd == 0:
        hwnd = GetConsoleWindow()
    if hwnd == 0:
        hwnd = GetDesktopWindow()
    print(f"DirectSound cooperative HWND: {hwnd}")
        
    # Initialize DirectSound
    if DirectSoundCreate(NULL, &m_lpDS, NULL) != DS_OK:
        ReleaseDSound()
        raise Exception("Failed to initialize DirectSound")

    # Set cooperative level
    hr = m_lpDS.SetCooperativeLevel(hwnd, DSSCL_PRIORITY)
    if  hr != DS_OK:
        ReleaseDSound()
        raise Exception(f"Failed to set cooperative level: HRESULT={hr}")

    memset(&dsbdesc,0x0,sizeof(DSBUFFERDESC))
    dsbdesc.dwSize = sizeof(DSBUFFERDESC)
    dsbdesc.dwFlags = DSBCAPS_PRIMARYBUFFER  # DSBCAPS_PRIMARYBUFFER
    dsbdesc.dwBufferBytes = 0
    dsbdesc.lpwfxFormat = NULL

    hr = m_lpDS.CreateSoundBuffer(&dsbdesc, &m_lpDSPrimary, NULL)
    if hr != 0:
        ReleaseDSound()
        raise RuntimeError(f"Failed to create sound Primarybuffer. HRESULT: {hr}")
    else:
        print(f"create sound Primarybuffer ok")
    
cdef void InitialBuffer():
    cdef DSBUFFERDESC dsbdesc
    cdef WAVEFORMATEX pcmwf
    
    # Initialize WAVEFORMATEX
    pcmwf.wFormatTag = WAVE_FORMAT_PCM
    pcmwf.nChannels = 1
    pcmwf.nSamplesPerSec = m_SampleRate.Rate
    pcmwf.nBlockAlign = <WORD>m_SampleRate.Bits // 8
    pcmwf.nAvgBytesPerSec = pcmwf.nSamplesPerSec * pcmwf.nBlockAlign
    pcmwf.wBitsPerSample = <WORD>m_SampleRate.Bits
    #pcmwf.cbSize = 0
    print(f"pcmwf: {pcmwf}")

    if( m_lpDSPrimary.SetFormat( &pcmwf ) != DS_OK ):
        ReleaseDSound()
        raise Exception("CDirectSound:SetFormat failed.")
    
    #if (&m_BufferSize)[0] < 2:
    #    (&m_BufferSize)[0] = 2 # 双缓冲
    print(f"m_BufferSize: {m_BufferSize}")
    (&m_dwDSBlockNum)[0] = m_BufferSize * 10
    (&m_dwDSBlockSize)[0] = <DWORD>(pcmwf.nAvgBytesPerSec * m_BufferSize / 60)
    (&m_dwDSBlockSize)[0] -= m_dwDSBlockSize % pcmwf.nBlockAlign
    (&m_dwDSBufferSize)[0] = m_dwDSBlockSize * m_dwDSBlockNum
    print(f"dwBufferBytes: {m_dwDSBufferSize}")
    (&m_dwDSLastBlock)[0] = 0

    # 复用已存在的流缓冲：只停止并清空，不重建
    if m_lpDSStream != NULL:
        StopDSound()
        print(f"reuse sound Streambuffer")
        return
        
    # 创建声音缓冲区
    memset(&dsbdesc,0x0,sizeof(DSBUFFERDESC))
    dsbdesc.dwSize = sizeof(DSBUFFERDESC)
    dsbdesc.dwFlags = DSBCAPS_GLOBALFOCUS | DSBCAPS_GETCURRENTPOSITION2|DSBCAPS_LOCSOFTWARE
    dsbdesc.dwBufferBytes = m_dwDSBufferSize
    dsbdesc.lpwfxFormat = &pcmwf
    
    hr = m_lpDS.CreateSoundBuffer(&dsbdesc, &m_lpDSStream, NULL)
    if hr != 0:
        ReleaseDSound()
        raise RuntimeError(f"Failed to create sound Streambuffer. HRESULT: {hr}")
    else:
        print(f"create sound Streambuffer ok")
    

cdef BYTE GetStreamLockPosition(DWORD* lpdwStart, DWORD* lpdwSize):
    cdef DWORD	dwPlayPos, dwWritePos
    cdef DWORD	writeBlock, targetBlock, playBlock
    if m_lpDSStream.GetCurrentPosition( &dwPlayPos, &dwWritePos ) == DS_OK:
        # ===== 修复：DirectSound 环形缓冲"写指针坑"，导致即将发声瞬间卡死 =====
        # 现象：进关卡开始播放音乐时，游戏停止但窗口仍在刷新、不报错。
        # 根因：旧代码只用写指针(dwWritePos)推算待锁定块 (writeBlock+1)，
        #       虽然取了播放指针(dwPlayPos)却完全没用。当播放线程追上写指针时，
        #       (writeBlock+1) 恰好就是播放指针正在读取的块，DirectSound 的
        #       Lock() 会一直等到该块播放完毕才返回 -> 主线程卡死在 SoundPlay()。
        #       这是 C++ 层的阻塞，不会抛 Python 异常，所以 update() 的异常捕获抓不到。
        #
        # 修改前代码：
        #   if( (dwWritePos // m_dwDSBlockSize) != m_dwDSLastBlock):
        #       (&m_dwDSLastBlock)[0] = dwWritePos // m_dwDSBlockSize
        #       dwWritePos = (((dwWritePos//m_dwDSBlockSize)+1)%m_dwDSBlockNum) * m_dwDSBlockSize
        #       lpdwStart[0] = dwWritePos
        #       lpdwSize[0] = m_dwDSBlockSize
        #       return 0xFF
        #
        # 修改后：写指针推进到新块时才补写，且待写块必须避开播放指针所在块。
        writeBlock = dwWritePos // m_dwDSBlockSize
        if writeBlock != m_dwDSLastBlock:
            targetBlock = (writeBlock + 1) % m_dwDSBlockNum
            playBlock   = dwPlayPos // m_dwDSBlockSize
            # 待写块正是播放块 = 缓冲已被播放反超，本帧跳过，绝不锁正在播放的块
            if targetBlock == playBlock:
                return 0x00
            (&m_dwDSLastBlock)[0] = writeBlock
            lpdwStart[0] = targetBlock * m_dwDSBlockSize
            lpdwSize[0]  = m_dwDSBlockSize
            return 0xFF
    return 0x00
       

# 生成正弦波数据块
cdef generate_sine_chunk(float frequency, float sample_rate, short* audio_data, DWORD num_samples):
    cdef int i
    for i in range(num_samples):
        audio_data[i] = <short>(32767 * sin(2 * M_PI * frequency * i / sample_rate))


def play_sound():

    InitialDSound()

    InitialBuffer()

    cdef DWORD chunk_size = <DWORD>(22050 * 1)
    cdef DWORD buffer_size = m_dwDSBufferSize

    # 播放声音
    hr = m_lpDSStream.Play(0, 0, 1)
    if hr != 0:
        #free(audio_data)
        m_lpDSStream.Release()
        m_lpDS.Release()
        raise RuntimeError(f"Failed to start playback. HRESULT: {hr}")

    # 锁定缓冲区并写入音频数据
    cdef void* pAudioPtr1 = NULL
    cdef void* pAudioPtr2 = NULL
    cdef DWORD dwAudioBytes1 = 0
    cdef DWORD dwAudioBytes2 = 0
    cdef short* audio_data = <short*>malloc(chunk_size * sizeof(short))
    generate_sine_chunk(440, 22050, audio_data, chunk_size)
    cdef DWORD audio_size  = chunk_size
    
    hr = m_lpDSStream.Lock(0, audio_size, &pAudioPtr1, &dwAudioBytes1, &pAudioPtr2, &dwAudioBytes2, 0)
    if hr == 0:
        memcpy(pAudioPtr1, audio_data, dwAudioBytes1)
        if pAudioPtr2:
            memcpy(pAudioPtr2, <char*>audio_data + dwAudioBytes1, dwAudioBytes2)
        m_lpDSStream.Unlock(pAudioPtr1, dwAudioBytes1, pAudioPtr2, dwAudioBytes2)
    else:
        #free(audio_data)
        m_lpDSStream.Release()
        m_lpDS.Release()
        raise RuntimeError(f"Failed to lock sound buffer. HRESULT: {hr}")

    
    # Keep references (in real code need proper cleanup)
    return 0


    
    
    
    

