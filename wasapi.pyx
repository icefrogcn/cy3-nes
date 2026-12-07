#cython:language_level=3
#cython: language=c++
# distutils: libraries = ole32 user32

from libc.math cimport sin, M_PI
from libc.stdint cimport int16_t, uint32_t
from libcpp cimport bool
cimport cython
cimport openmp

# Windows SDK 头文件
from windows cimport *
from wasapi cimport *


cdef class SineWavePlayer():

    def __init__(self, int frequency=440, float amplitude=0.5):
        #self.pAudioClient = NULL
        #self.pRenderClient = NULL
        self.hEvent = NULL
        self.buffer_frame_count = 0
        self.phase = 0.0
        self.frequency = frequency
        self.amplitude = amplitude
        self.is_playing = False

    def __dealloc__(self):
        self.stop()

    # 初始化音频设备
    def initialize(self, int sample_rate=44100, int channels=1):
        cdef:
            HRESULT hr
            IMMDeviceEnumerator* pEnumerator = NULL
            IMMDevice* pDevice = NULL

        # 初始化 COM 库
        hr = CoInitializeEx(NULL, 0x0)  # COINIT_MULTITHREADED

        # 创建设备枚举器
        hr = CoCreateInstance(
            CLSID_MMDeviceEnumerator, NULL, 0x17,  # CLSCTX_ALL
            IID_IMMDeviceEnumerator, <void**>&pEnumerator
        )

        # 获取默认播放设备
        hr = pEnumerator.GetDefaultAudioEndpoint(eRender, eConsole, &pDevice)  # eConsole, playback
        hr = pDevice.Activate(IID_IAudioClient, 0x17, NULL, <void**>&pAudioClient)

        # 配置音频格式 (16-bit PCM)
        self.wave_format.wFormatTag = 1  # WAVE_FORMAT_PCM
        self.wave_format.nChannels = channels
        self.wave_format.nSamplesPerSec = sample_rate
        self.wave_format.wBitsPerSample = 16
        self.wave_format.nBlockAlign = channels * 2  # 16-bit = 2 bytes
        self.wave_format.nAvgBytesPerSec = sample_rate * self.wave_format.nBlockAlign

        # 初始化音频客户端
        hr = pAudioClient.Initialize(
            0,                # 共享模式 (AUDCLNT_SHAREMODE_SHARED)
            0x80000000,       # 事件回调 (AUDCLNT_STREAMFLAGS_EVENTCALLBACK)
            10000000,         # 缓冲区时长 100ms (10,000,000 纳秒)
            0,               
            &self.wave_format, 
            NULL
        )

        # 获取缓冲区大小
        hr = pAudioClient.GetBufferSize(&self.buffer_frame_count)

        # 创建事件句柄
        self.hEvent = CreateEventW(NULL, False, False, NULL)
        hr = pAudioClient.SetEventHandle(self.hEvent)

        # 获取渲染客户端接口
        hr = pAudioClient.GetService(IID_IAudioRenderClient, <void**>&pIAudioRenderClient)

        # 计算相位增量
        cdef double sample_rate_d = sample_rate
        self.phase_increment = 2 * M_PI * self.frequency / sample_rate_d

    # 启动播放线程
    def start(self):
        cdef HRESULT hr = self.pAudioClient.Start()
        if hr != 0:
            raise RuntimeError("Failed to start playback")
        self.is_playing = True

        # 启动独立线程填充数据
        import threading
        threading.Thread(target=self._fill_buffer_loop, daemon=True).start()

    # 停止播放
    def stop(self):
        if self.is_playing:
            self.pAudioClient.Stop()
            self.is_playing = False
        if self.hEvent:
            CloseHandle(self.hEvent)
            self.hEvent = NULL

    # 缓冲区填充循环
    cdef _fill_buffer_loop(self):
        cdef:
            int16_t* pData = NULL
            UINT num_frames_available
            UINT padding_frames
            UINT frames_to_write

        while self.is_playing:
            # 等待缓冲区可写入事件
            WaitForSingleObject(self.hEvent, 0xFFFFFFFF)

            # 查询可用空间
            pAudioClient.GetCurrentPadding(&padding_frames)
            num_frames_available = self.buffer_frame_count - padding_frames

            if num_frames_available > 0:
                # 获取缓冲区指针
                hr = pIAudioRenderClient.GetBuffer(num_frames_available, &pData)
                if hr == 0 and pData != NULL:
                    # 生成正弦波并写入缓冲区
                    self._generate_sine_wave(pData, num_frames_available)
                    hr = pIAudioRenderClient.ReleaseBuffer(num_frames_available, 0)

    # 生成正弦波数据 (16-bit PCM)
    cdef _generate_sine_wave(self, int16_t* buffer, UINT num_frames):
        cdef:
            int i
            double sample
            int16_t max_amplitude = <int16_t>(32767 * self.amplitude)  # 16-bit范围: -32768~32767

        for i in range(num_frames):
            sample = sin(self.phase) * max_amplitude
            buffer[i] = <int16_t>sample
            self.phase += self.phase_increment

            # 相位归一化，防止溢出
            if self.phase >= 2 * M_PI:
                self.phase -= 2 * M_PI