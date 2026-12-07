#cython:language_level=3
#cython: language=c++
# distutils: libraries = dsound ole32 user32

from libc.stdlib cimport malloc, free
from libc.string cimport memcpy, memset
from libc.math cimport sin, M_PI
#from ctypes.wintypes import HRESULT, LPGUID, DWORD, WAVEFORMATEX, HANDLE

cdef extern from "windows.h":
    ctypedef unsigned short WORD
    
    ctypedef unsigned long DWORD
    ctypedef DWORD HRESULT
    ctypedef void* LPVOID
    ctypedef DWORD* LPDWORD
    ctypedef long long HWND
    ctypedef struct GUID:
        unsigned long  Data1
        unsigned short Data2
        unsigned short Data3
        unsigned char  Data4[ 8 ]
    GUID GUID_NULL

    HWND GetConsoleWindow()
    HWND GetForegroundWindow()
    HWND GetDesktopWindow()
    
cdef extern from "dsound.h":
    ctypedef struct IDirectSound:
        HRESULT SetCooperativeLevel(HWND hwnd, DWORD dwLevel)
        HRESULT CreateSoundBuffer(DSBUFFERDESC* lpcDSBufferDesc, IDirectSoundBuffer** lplpDirectSoundBuffer, void* pUnkOuter)
        HRESULT Release()
        HRESULT Initialize(LPCGUID, pcGuidDevice)

    cdef IDirectSound* LPDirectSound
    
    ctypedef struct IDirectSoundBuffer:
        HRESULT Lock(DWORD dwOffset, DWORD dwBytes, LPVOID *ppvAudioPtr1, LPDWORD pdwAudioBytes1,
                     LPVOID *ppvAudioPtr2, LPDWORD pdwAudioBytes2, DWORD dwFlags)
        HRESULT Unlock(LPVOID pvAudioPtr1, DWORD dwAudioBytes1, LPVOID pvAudioPtr2, DWORD dwAudioBytes2)
        HRESULT Play(DWORD dwReserved1, DWORD dwPriority, DWORD dwFlags)
        HRESULT Stop()
        HRESULT Release()
        HRESULT SetFormat(WAVEFORMATEX* pcfxFormat)

    HRESULT DirectSoundCreate(GUID* pcGuidDevice, IDirectSound** ppDS, void* pUnkOuter)
    
    # DirectSound CLSID and IID
    GUID CLSID_DirectSound = GUID(0x47D4D946, 0x62E8, 0x11CF, [0x93, 0xBC, 0x44, 0x45, 0x53, 0x54, 0x00, 0x00]) 
    GUID IID_IDirectSound = GUID(0x279AFA83, 0x4981, 0x11CE, [0xA5, 0x21, 0x00, 0x20, 0xAF, 0x0B, 0xE5, 0x60])

    # Constants
    # DirectSound 协作级别标志
    DWORD DSSCL_NORMAL
    DWORD DSSCL_PRIORITY
    DWORD DSSCL_EXCLUSIVE
    DWORD DSSCL_WRITEPRIMARY

    # 缓冲区标志
    DWORD DSBCAPS_PRIMARYBUFFER
    DWORD DSBCAPS_CTRLVOLUME
    DWORD DSBCAPS_GLOBALFOCUS
    DWORD DSBCAPS_LOCSOFTWARE
    DWORD DSBCAPS_GETCURRENTPOSITION2

    ctypedef struct DSBUFFERDESC:
        DWORD dwSize
        DWORD dwFlags
        DWORD dwBufferBytes
        DWORD dwReserved
        LPVOID lpwfxFormat

cdef extern from "mmsystem.h":
    ctypedef struct WAVEFORMATEX:
        WORD  wFormatTag
        WORD  nChannels
        DWORD nSamplesPerSec
        DWORD nAvgBytesPerSec
        WORD  nBlockAlign
        WORD  wBitsPerSample
        WORD  cbSize

    DWORD WAVE_FORMAT_PCM
    
cdef extern from "guiddef.h":
    void DEFINE_GUID(name, l, w1, w2, b1, b2, b3, b4, b5, b6, b7, b8)
    #ctypedef GUID IID
    #ctypedef IID* LPIID


cdef long DS_OK = 0
cdef long DS_False = 1

cdef IDirectSound* m_lpDS = NULL
cdef IDirectSoundBuffer* m_lpDSPrimary = NULL
cdef IDirectSoundBuffer* m_lpDSStream = NULL

ctypedef	struct	tagSAMPLERATE:
    DWORD Rate
    DWORD Bits
cdef tagSAMPLERATE m_SampleRate
m_SampleRate.Rate = 44100
m_SampleRate.Bits = 16

cdef int m_BufferSize = 0
cdef int* lpBufferSize = &m_BufferSize

cdef DWORD m_dwDSBufferSize
cdef DWORD* lpdwDSBufferSize = &m_dwDSBufferSize
cdef DWORD m_dwDSBlockSize
cdef DWORD* lpdwDSBlockSize = &m_dwDSBlockSize
cdef DWORD m_dwDSBlockNum
cdef DWORD* lpdwDSBlockNum = &m_dwDSBlockNum
cdef DWORD m_dwDSLastBlock
cdef DWORD* lpdwDSLastBlock = &m_dwDSLastBlock

from apu import sample_rate
#sample_rate = 22050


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
    pcmwf.nBlockAlign = m_SampleRate.Bits // 8
    pcmwf.nAvgBytesPerSec = pcmwf.nSamplesPerSec * pcmwf.nBlockAlign
    pcmwf.wBitsPerSample = m_SampleRate.Bits
    pcmwf.cbSize = 0
    print(f"pcmwf: {pcmwf}")

    if( m_lpDSPrimary.SetFormat( &pcmwf ) != DS_OK ):
        raise Exception("CDirectSound:SetFormat failed.")
    
    if lpBufferSize[0] < 2:
        lpBufferSize[0] = 2 # 双缓冲
    print(f"lpBufferSize[0]: {lpBufferSize[0]}")
    print(f"m_BufferSize: {m_BufferSize}")
    lpdwDSBlockNum[0] = lpBufferSize[0] * 10
    lpdwDSBlockSize[0] = <DWORD>(pcmwf.nAvgBytesPerSec * lpBufferSize[0] / 60)
    lpdwDSBlockSize[0] -= lpdwDSBlockSize[0] % pcmwf.nBlockAlign
    print(f"lpdwDSBlockSize[0]: {m_dwDSBlockSize}")
    (&m_dwDSBufferSize)[0] = lpdwDSBlockSize[0] * lpdwDSBlockNum[0]
    lpdwDSLastBlock[0] = 0
        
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


# 生成正弦波数据块
cdef generate_sine_chunk(float frequency, float sample_rate, short* audio_data, DWORD num_samples):
    cdef int i
    for i in range(num_samples):
        audio_data[i] = <short>(32767 * sin(2 * M_PI * frequency * i / sample_rate))


def play_sound():

    cdef WAVEFORMATEX wfx
    

    InitialDSound()

    InitialBuffer()

    cdef DWORD chunk_size = <DWORD>(22050 * 1)
    cdef DWORD buffer_size = lpdwDSBufferSize[0]  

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


    
    
    
    

