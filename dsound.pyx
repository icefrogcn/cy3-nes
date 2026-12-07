#cython:language_level=3
#cython: language=c++
# distutils: libraries = dsound ole32 user32

from libc.stdlib cimport malloc, free
from libc.string cimport memcpy, memset
from libc.math cimport sin, M_PI

m_SampleRate.Rate = 22050
m_SampleRate.Bits = 8

cdef class dSound():
    pass
            
def PYDirectSoundCreate(pcGuidDevice,pUnkOuter):
    # Initialize DirectSound
    if DirectSoundCreate(NULL, &m_lpDS, NULL) != DS_OK:
        raise Exception("Failed to initialize DirectSound")
    return PY_LPIDIRECTSOUND()


cdef class PY_LPIDIRECTSOUND():
    def __init__(self):
        pass
        
    def SetCooperativeLevel(self, hw, dwLevel):
        '''
        hw: 窗口句柄
        dwLevel:优先协作级别
        '''
        # 获取控制台窗口句柄
        cdef HWND hwnd = GetForegroundWindow()
        if hwnd:
            print(f"当前活动窗口的句柄: {hwnd}")
        # Set cooperative level
        if  m_lpDS.SetCooperativeLevel(hwnd, dwLevel) != DS_OK: #DSSCL_PRIORITY
            m_lpDS.Release()
            raise Exception(f"Failed to set cooperative level")
    
    def CreateSoundBuffer(self):
        cdef DSBUFFERDESC dsbdesc
        memset(&dsbdesc,0x0,sizeof(DSBUFFERDESC))
        dsbdesc.dwSize = sizeof(DSBUFFERDESC)
        dsbdesc.dwFlags = DSBCAPS_PRIMARYBUFFER  # DSBCAPS_PRIMARYBUFFER
        dsbdesc.dwBufferBytes = 0
        dsbdesc.lpwfxFormat = NULL
    
        hr = m_lpDS.CreateSoundBuffer(&dsbdesc, &m_lpDSPrimary, NULL)
        if hr != 0:
            m_lpDS.Release()
            raise RuntimeError(f"Failed to create sound Primarybuffer. HRESULT: {hr}")
        else:
            print(f"create sound Primarybuffer ok")
        return PY_lpDSPrimary()



cdef class PY_LPDIRECTSOUNDBUFFER():
    def __init__(self):
        pass
    

cdef class PY_lpDSPrimary(PY_LPDIRECTSOUNDBUFFER):
    def __init__(self):
        pass
    def Play(self, dwReserved1, dwPriority, dwFlags):
        m_lpDSPrimary.Play(dwReserved1, dwPriority, dwFlags)
        
cdef class PY_lpDSStream(PY_LPDIRECTSOUNDBUFFER):
    def __init__(self):
        pass
    def Play(self, DWORD dwReserved1, DWORD dwPriority, DWORD dwFlags):
        cdef hr = m_lpDSStream.Play(dwReserved1, dwPriority, dwFlags)
        if hr != 0:
            m_lpDSStream.Release()
            m_lpDS.Release()
            raise RuntimeError(f"Failed to start playback. HRESULT: {hr}")
    def Stop(self):
        m_lpDSStream.Stop() 
        
    def Update(self, short[:] audio_data):
        print(audio_data)
        # 锁定缓冲区并写入音频数据
        cdef void* pAudioPtr1 = NULL
        cdef void* pAudioPtr2 = NULL
        cdef DWORD dwAudioBytes1 = 0
        cdef DWORD dwAudioBytes2 = 0
        #generate_sine_chunk(440, 22050, audio_data, chunk_size)
        cdef DWORD chunk_size = <DWORD>(22050)
        cdef DWORD audio_size  = audio_data.shape[0]
        
        hr = m_lpDSStream.Lock(0, audio_size, &pAudioPtr1, &dwAudioBytes1, &pAudioPtr2, &dwAudioBytes2, 0)
        if hr == 0:
            memcpy(pAudioPtr1, &audio_data[0], dwAudioBytes1)
            if pAudioPtr2:
                memcpy(pAudioPtr2, <char*>&audio_data[0] + dwAudioBytes1, dwAudioBytes2)
            m_lpDSStream.Unlock(pAudioPtr1, dwAudioBytes1, pAudioPtr2, dwAudioBytes2)
        else:
            #free(audio_data)
            m_lpDSStream.Release()
            m_lpDS.Release()
            raise RuntimeError(f"Failed to lock sound buffer. HRESULT: {hr}")

def InitialBuffer():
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
        raise Exception("CDirectSound:m_lpDSPrimary SetFormat failed.")
        
    # 创建声音缓冲区
    if (&m_BufferSize)[0] < 2:
        (&m_BufferSize)[0] = 2 # 双缓冲
    print(f"m_BufferSize: {m_BufferSize}")
    (&m_dwDSBlockNum)[0] = m_BufferSize * 10
    (&m_dwDSBlockSize)[0] = <DWORD>(pcmwf.nAvgBytesPerSec * m_BufferSize / 60)
    (&m_dwDSBlockSize)[0] -= m_dwDSBlockSize % pcmwf.nBlockAlign
    (&m_dwDSBufferSize)[0] = m_dwDSBlockSize * m_dwDSBlockNum
    print(f"dwBufferBytes: {m_dwDSBufferSize}")
    (&m_dwDSLastBlock)[0] = 0

    
    cdef DSBUFFERDESC dsbdesc
    memset(&dsbdesc,0x0,sizeof(DSBUFFERDESC))
    dsbdesc.dwSize = sizeof(DSBUFFERDESC)
    dsbdesc.dwFlags = DSBCAPS_GLOBALFOCUS | DSBCAPS_GETCURRENTPOSITION2|DSBCAPS_LOCSOFTWARE
    dsbdesc.dwBufferBytes = m_dwDSBufferSize
    dsbdesc.lpwfxFormat = &pcmwf

    hr = m_lpDS.CreateSoundBuffer(&dsbdesc, &m_lpDSStream, NULL)
    if hr != 0:
        m_lpDS.Release()
        raise RuntimeError(f"Failed to create sound Streambuffer. HRESULT: {hr}")
    else:
        print(f"create sound Streambuffer ok")
    return PY_lpDSStream()
    
'''
cdef void InitialDSound():
    cdef DSBUFFERDESC dsbdesc
    
    # 获取控制台窗口句柄
    cdef HWND hwnd = GetForegroundWindow()
    if hwnd:
        print(f"当前活动窗口的句柄: {hwnd}")
        
    # Initialize DirectSound
    if DirectSoundCreate(NULL, &m_lpDS, NULL) != DS_OK:
        raise Exception("Failed to initialize DirectSound")

    # Set cooperative level
    hr = m_lpDS.SetCooperativeLevel(hwnd, DSSCL_PRIORITY)
    if  hr != DS_OK:
        m_lpDS.Release()
        raise Exception(f"Failed to set cooperative level: HRESULT={hr}")

    memset(&dsbdesc,0x0,sizeof(DSBUFFERDESC))
    dsbdesc.dwSize = sizeof(DSBUFFERDESC)
    dsbdesc.dwFlags = DSBCAPS_PRIMARYBUFFER  # DSBCAPS_PRIMARYBUFFER
    dsbdesc.dwBufferBytes = 0
    dsbdesc.lpwfxFormat = NULL

    hr = m_lpDS.CreateSoundBuffer(&dsbdesc, &m_lpDSPrimary, NULL)
    if hr != 0:
        m_lpDS.Release()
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
        
    # 创建声音缓冲区
    memset(&dsbdesc,0x0,sizeof(DSBUFFERDESC))
    dsbdesc.dwSize = sizeof(DSBUFFERDESC)
    dsbdesc.dwFlags = DSBCAPS_GLOBALFOCUS | DSBCAPS_GETCURRENTPOSITION2|DSBCAPS_LOCSOFTWARE
    dsbdesc.dwBufferBytes = m_dwDSBufferSize
    dsbdesc.lpwfxFormat = &pcmwf
    
    hr = m_lpDS.CreateSoundBuffer(&dsbdesc, &m_lpDSStream, NULL)
    if hr != 0:
        m_lpDS.Release()
        raise RuntimeError(f"Failed to create sound Streambuffer. HRESULT: {hr}")
    else:
        print(f"create sound Streambuffer ok")
    

cdef BYTE GetStreamLockPosition(DWORD* lpdwStart, DWORD* lpdwSize):
    cdef DWORD	dwPlayPos, dwWritePos
    if m_lpDSStream.GetCurrentPosition( &dwPlayPos, &dwWritePos ) == DS_OK:
       if( (dwWritePos // m_dwDSBlockSize) != m_dwDSLastBlock):
           (&m_dwDSLastBlock)[0] = dwWritePos // m_dwDSBlockSize
           dwWritePos = (((dwWritePos//m_dwDSBlockSize)+1)%m_dwDSBlockNum) * m_dwDSBlockSize
           lpdwStart[0] = dwWritePos
           lpdwSize[0] = m_dwDSBlockSize
           return 0xFF
    return 0x00
       
'''
# 生成正弦波数据块
cdef generate_sine_chunk(float frequency, float sample_rate, short* audio_data, DWORD num_samples):
    cdef int i
    for i in range(num_samples):
        audio_data[i] = <short>(32767 * sin(2 * M_PI * frequency * i / sample_rate))


def play_sound():

    cdef DWORD chunk_size = <DWORD>(22050)
    cdef DWORD buffer_size = m_dwDSBufferSize

    cdef short* audio_data = <short*>malloc(chunk_size * sizeof(short))
    
    
    # 锁定缓冲区并写入音频数据
    cdef void* pAudioPtr1 = NULL
    cdef void* pAudioPtr2 = NULL
    cdef DWORD dwAudioBytes1 = 0
    cdef DWORD dwAudioBytes2 = 0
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


    
    
    
    

