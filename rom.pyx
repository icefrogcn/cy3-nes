#distutils: language=c++
#cython: language_level=3
import os,time

from rom cimport *

from libc.stdlib cimport malloc, free
from libc.stdio cimport FILE, fopen, fread, fscanf, fclose, fseek, SEEK_END, SEEK_SET, ftell, stdout, stderr
from libc.string cimport memcpy,memset
from cpython.array cimport array,clone



cdef class ROM(object):
        
    def __init__(self,filename):
        self.insertCARD(filename)

    cdef char insertCARD(self,filename):
        with open(filename,'rb') as f:
            self.data = array('B',f.read())
        memcpy( &self.header, &self.data[0], sizeof(NESHEADER) )
        
        if ''.join([chr(i) for i in self.data[:0x4]]) == 'NES\x1a':
            print(f'{filename} ROM OK!')
        else:
            print(f'{filename} Invalid Header')
            return 0
        #self.data = data
        self.name = array('B', list(os.path.basename(filename.replace('\\', '/')).encode('utf8')))
        cdef long long PRGoffset
        cdef long PRGsize, CHRsize
        PRGsize = self.header.PRG_PAGE_SIZE*0x4000
        print(self.header.PRG_PAGE_SIZE)
        CHRsize = self.header.CHR_PAGE_SIZE*0x2000
        PRGoffset = sizeof(NESHEADER)
        CHRoffset = PRGoffset + PRGsize
        
        self.lpPRG = <unsigned char*>malloc(PRGsize)
        memset(self.lpPRG,0,PRGsize)
        print(self.lpPRG)
        
        print(self.header)
        memcpy( self.lpPRG, &self.data[0+PRGoffset], PRGsize )
        self.PROM = self.data[PRGoffset: PRGoffset + self.PROM_SIZE * 0x4000]
        #memcpy(&self.PROM[0], self.lpPRG, PRGsize )
        print(self.lpPRG)

        if CHRsize>0:
            self.lpCHR = <unsigned char *>malloc(CHRsize)
            memcpy( self.lpCHR, &self.data[0+CHRoffset], CHRsize )

        global Mapper
        Mapper = self.GetMapperNo()
        self.info()
        return 1
    
    @property
    def NESHEADER(self)-> NESHEADER:
        return self.header
        
    @property
    def NESHEADER_SIZE(self) -> int:
        return 0x10
    @property
    def ROMDATA(self):
        return self.data[self.NESHEADER_SIZE:]

    @property
    def PROM_SIZE(self):
        return self.PROM_16K_SIZE
    @property
    def VROM_SIZE(self):
        return self.VROM_8K_SIZE
    @property
    def AndIt(self) -> int:
        if self.VROM_SIZE:
            return self.VROM_SIZE - 1
    

    cdef LPBYTE GetPROM(self):
        return self.lpPRG
    cdef LPBYTE GetVROM(self):
        return self.lpCHR

    #@property
    #def PROM(self):
        #return self.ROMDATA[: self.PROM_SIZE * 0x4000]
    @property
    def VROM(self):
        PrgMark = self.PROM_SIZE * 0x4000
        if self.VROM_SIZE:
            return self.ROMDATA[PrgMark: self.VROM_SIZE * 0x2000 + PrgMark]
        else:
            return 0

    @property
    def Mapper(self):
        return (self.ROMCtrl2 & 0xF0) | ((self.ROMCtrl & 0xF0) >> 4)

    @property
    def Trainer(self):
        return self.ROMCtrl & 0x4

    @property
    def Mirroring(self):
        return self.ROMCtrl & 0x1
    #@Mirroring.setter
    #def Mirroring(self,value):
        #self.REG[0] = value

    cdef unsigned char IsVMIRROR(self):
        return self.header.control1 & 1

    @property
    def FourScreen(self):
        return self.ROMCtrl & 0x8
    
    def Is4SCREEN(self):
        return self.header.control1 & 0x8

    @property
    def UsesSRAM(self):
        return True if self.ROMCtrl & 0x2 else False


    @property
    def PROM_8K_SIZE(self):
        return self.PROM_16K_SIZE << 1
    @property
    def PROM_16K_SIZE(self):
        return self.data[0x4]
    @property
    def PROM_32K_SIZE(self):
        return self.PROM_16K_SIZE >> 1
    @property
    def VROM_1K_SIZE(self):
        return self.VROM_8K_SIZE << 3
    @property
    def VROM_2K_SIZE(self):
        return self.VROM_8K_SIZE << 2
    @property
    def VROM_4K_SIZE(self):
        return self.VROM_8K_SIZE << 1
    @property
    def VROM_8K_SIZE(self):
        return self.data[0x5]

    @property
    def ROMCtrl(self):
        return self.data[6]
    @property
    def ROMCtrl2(self):
        return self.data[7]


        
    cdef void info(self):
        #print (self.name , " ROM OK")
        print (f"[ {self.PROM_16K_SIZE:3} ] 16kB ROM Bank(s)")
        print (f"[ {self.VROM_8K_SIZE:3} ] 8kB CHR Bank(s)")
        print (f"[ {self.header.control1:3} ] ROM Control Byte #1")
        print (f"[ {self.header.control2:3} ] ROM Control Byte #2")
        print (f"[ {self.Mapper:3} ] Mapper")
        print (f"Mirroring={self.Mirroring}  Trainer={self.Trainer}  FourScreen={self.FourScreen}  SRAM={self.UsesSRAM}")
        if self.Trainer:
            print ("Error: Trainer not yet supported.") 


def load_rom_file(filename):
    """读取整个 ROM 文件（保留旧行为，供需要完整数据的地方使用）。"""
    with open(filename,'rb') as f:
        data = f.read()

    if bytes(data[:4]) == b'NES\x1a':
        print(f'{filename} ROM OK!')
    else:
        print(f'{filename} Invalid Header')
        return 0
    return data


# 兼容旧代码里的 `from rom import LoadROM`
LoadROM = load_rom_file


def read_rom_mapper(filename):
    """只读 NES 头的前 8 字节拿 mapper，清单扫描不再读取整个 ROM。"""
    try:
        with open(filename, 'rb') as f:
            header = f.read(8)
    except OSError:
        return -1
    if len(header) < 8:
        return -1
    return ((header[6] & 0xF0) >> 4) | (header[7] & 0xF0)


cdef class ROMHOUSE():

    ROMS_DIR = os.getcwd()+ '\\roms\\'
    #ROMS_DIR = 'F:\\individual_\\Amuse\\EMU\\FCSpec\\' 


    def __init__(self):
        pass


    @classmethod
    def LoadROM(cls, filename):
        return load_rom_file(filename)

    @classmethod
    def calculate_Mapper(cls, NESHEADER):
        return  ((NESHEADER[6] & 0xF0) >> 4) | (NESHEADER[7] & 0xF0)

    @classmethod
    def get_Mapper_by_fn(cls, filename):
        return read_rom_mapper(filename)
                        
    @classmethod
    def roms_list(cls):
        return [item for item in os.listdir(cls.ROMS_DIR) if ".nes" in item.lower()]

    @classmethod
    def get_roms_mapper_fast(cls, roms_list):
        """给 UI 清单用的快速版本：每个 ROM 只读 8 字节。"""
        roms_info = []
        for i, item in enumerate(roms_list):
            roms_info.append([i, item, read_rom_mapper(cls.ROMS_DIR + item)])
        return roms_info

    @classmethod
    def get_roms_mapper(cls, roms_list):
        return cls.get_roms_mapper_fast(roms_list)
    @classmethod
    def show_choose(cls, ROMS_INFO):
        for item in ROMS_INFO:
            print (item[0],item[1],item[2])
        print ("---------------")
        print ('choose a number as a selection.')

    def info(self):
    
        print (f"[ {self.ROM.PROM_16K_SIZE:3} ] 16kB ROM Bank(s)")
        print (f"[ {self.ROM.VROM_8K_SIZE:3} ] 8kB CHR Bank(s)")
        print (f"[ {self.ROM.ROMCtrl:3} ] ROM Control Byte #1")
        print (f"[ {self.ROM.ROMCtrl2:3} ] ROM Control Byte #2")
        print (f"[ {self.ROM.Mapper:3} ] Mapper")
        print (f"Mirroring={self.ROM.Mirroring}  Trainer={self.ROM.Trainer}  FourScreen={self.ROM.FourScreen}  SRAM={self.ROM.UsesSRAM}")
        if self.ROM.Trainer:
            print ("Error: Trainer not yet supported.") #, VERSION 

def ROMinfo(ROM):
    
    print (f"[ {ROM.PROM_16K_SIZE:3} ] 16kB ROM Bank(s)")
    print (f"[ {ROM.VROM_8K_SIZE:3} ] 8kB CHR Bank(s)")
    print (f"[ {ROM.ROMCtrl:3} ] ROM Control Byte #1")
    print (f"[ {ROM.ROMCtrl2:3} ] ROM Control Byte #2")
    print (f"[ {ROM.Mapper:3} ] Mapper")
    print (f"Mirroring={ROM.Mirroring}  Trainer={ROM.Trainer}  FourScreen={ROM.FourScreen}  SRAM={ROM.UsesSRAM}")
    if ROM.Trainer:
        print ("Error: Trainer not yet supported.") #, VERSION 













        
