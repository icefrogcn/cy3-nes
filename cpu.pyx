#cython: language=c++
#cython: language_level=3

from libc.stdlib cimport malloc, free
from libc.string cimport memcpy, memset

#cimport numpy as np

from cpu cimport *




# Vector
cdef unsigned short NMI_VECTOR = 0xFFFA
cdef unsigned short RES_VECTOR = 0xFFFC
cdef unsigned short IRQ_VECTOR = 0xFFFE

cdef float CpuClock = 1789772.5

ScanlineCycles = 1364
FETCH_CYCLES = 8
HDrawCycles = 1024
HBlankCycles = 340


cdef BYTE[0x100] ZN_Table
STACK = &RAM[0x0100]
            
cdef class CPU6502(object):
    
    def __init__(self,nes):
        #self.R = R
        #memset(&R,0x0,sizeof(R))
        #self.reset6502()
        self.MMU = nes.MMU
        self.NES = nes
        #self.DT = 0
        #self.WT = 0 
        #self.EA = 0
        #self.ET = 0
        
        self.nmicount = 0

        self.clockticks6502 = 0
        self.exec_cycles = 0
        self.opcode = 0

        self.DMA_cycles = 0
        self.TOTAL_cycles = 0

        ZN_Table[0] = Z_FLAG
        for i in range(1,256):
            ZN_Table[i] = i&N_FLAG


        
        
        self.FrameFlag = 0
        self.isDraw = 0
        self.Frames = 0
        self.RenderMethod = 0
        
        self.MAPPER = nes.MAPPER
        self.PPU = nes.PPU
        
        self.APU = nes.APU
        self.ChannelWrite = self.MMU.ChannelWrite
        self.SoundWrite = self.MMU.SoundWrite

        
        self.JOYPAD = nes.JOYPAD

        
        
        self.Running = 1
        
    def R(self):
        return R
    
    @property
    def RAM(self):
        return RAM
    @property
    def bank0(self):
        return RAM
    #@property
    #def STACK(self):
    #    return self.MMU.RAM[0][0x100:0x200]
    @property
    def Sound(self):
        return self.MMU.RAM[0:0x100]
    @property
    def CPUREG(self):
        return self.MMU.CPUREG
    @property
    def ChannelWrite(self):
        return self.MMU.ChannelWrite
    @property
    def SoundWrite(self):
        return self.MMU.SoundWrite
    @property
    def APUbuffer(self):
        return self.MMU.APUbuffer
    
    @property
    def FrameIrqCycles(self):
        return 29780.5

    @property
    def debug(self):
        return 0
    cdef inline BYTE ZPRD(self, WORD A):   return RAM[<BYTE>A]
    cdef inline WORD ZPRDW(self,WORD A):   return RAM[<BYTE>A] + (RAM[<BYTE>(A+1)]<<8)#(self.bank0[(A + 1)& 0xFF] << 8)
    
    cdef inline void ZPWR(self,WORD A, BYTE V): RAM[<BYTE>A] = V
        
    cdef ZPWRW(self,WORD A, WORD V):
        self.bank0[A & 0xFF] = V & 0xFF
        self.bank0[(A+1) & 0xFF] = V >> 8
    
    cdef inline void ADD_CYCLE(self,INT V):self.exec_cycles += V
    
    cdef void CHECK_EA(self):
        if((T.ET&0xFF00) != (T.EA&0xFF00) ):self.ADD_CYCLE(1); 
    
    cdef void SET_ZN_FLAG(self,WORD A):
        R.P &= ~(Z_FLAG|N_FLAG)
        R.P |= ZN_Table[A & 0xFF]
    
    #def SET_FLAG(self, V):        R.P |=  V
    #def CLR_FLAG(self, V):        R.P &= ~(V)
    cdef void TST_FLAG(self, BYTE F, BYTE V):
        R.P &= ~(V);
        if (F):R.P |= V
    #def CHK_FLAG(self, V):        return R.P & V

    'WT .... WORD TEMP'
    'EA .... EFFECTIVE ADDRESS'
    'ET .... EFFECTIVE ADDRESS TEMP'
    'DT .... DATA'

    cdef void MR_IM(self):
        T.DT = self.OP6502(R.PC);R.PC += 1
    cdef void MR_ZP(self):
        T.EA = self.OP6502(R.PC);R.PC += 1
        T.DT = self.ZPRD(T.EA)
    cdef void MR_ZX(self):
        #cdef WORD DT
        T.DT = self.OP6502(R.PC);R.PC += 1
        T.EA = T.DT + R.X
        T.DT = self.ZPRD(T.EA)
    cdef void MR_ZY(self):
        #cdef WORD DT
        T.DT = self.OP6502(R.PC);R.PC += 1
        T.EA = T.DT + R.Y
        T.DT = self.ZPRD(T.EA)
        
    cdef void MR_AB(self):
        self.EA_AB()
        T.DT = self.RD6502(T.EA)
    cdef void MR_AX(self):
        self.EA_AX()
        T.DT = self.RD6502(T.EA)
    cdef void MR_AY(self):
        self.EA_AY()
        T.DT = self.RD6502(T.EA)

    cdef void MR_IX(self):
        self.EA_IX()
        T.DT = self.RD6502(T.EA)
    cdef void MR_IY(self):
        self.EA_IY()
        T.DT = self.RD6502(T.EA)
    
    'EFFECTIVE ADDRESS'
    cdef void EA_ZP(self):
        T.EA = self.OP6502(R.PC);R.PC += 1
    cdef void EA_ZX(self):
        T.DT = self.OP6502(R.PC);R.PC += 1
        T.EA = T.DT + R.X
    cdef void EA_ZY(self):
        T.DT = self.OP6502(R.PC);R.PC += 1
        T.EA = T.DT + R.Y
    cdef void EA_AB(self):
        T.EA = self.OP6502W(R.PC);R.PC += 2
    cdef void EA_AX(self):
        T.ET = self.OP6502W(R.PC);R.PC += 2
        T.EA = T.ET + R.X
    cdef void EA_AY(self):
        T.ET = self.OP6502W(R.PC);R.PC += 2
        T.EA = T.ET + R.Y
    cdef void EA_IX(self):
        T.DT = self.OP6502(R.PC);R.PC += 1
        T.EA = self.ZPRDW(T.DT + R.X)
    cdef void EA_IY(self):
        T.DT = self.OP6502(R.PC);R.PC += 1
        T.ET = self.ZPRDW(T.DT)
        T.EA = T.ET + R.Y

    cdef void MW_ZP(self):
        self.ZPWR(T.EA, T.DT)
    cdef void MW_EA(self):
        self.WR6502(T.EA, T.DT)

    'STACK'
    cdef void PUSH(self, BYTE value):
        self.STACK[R.S & 0xFF] = value
        R.S -= 1
        R.S &= 0xFF
      
    cdef BYTE POP(self):
        R.S += 1
        R.S &= 0xFF
        return self.STACK[R.S]

    '''
    ' This is where all 6502 instructions are kept.'
    ' ADC (NV----ZC) '
    cdef void ADC(self):
        T.WT = 0x100 + R.A + T.DT + (R.P & C_FLAG) - 0x100      #fix overflow
        TST_FLAG( T.WT > 0xFF, C_FLAG )	
        TST_FLAG( ((~(R.A^T.DT)) & (R.A ^ T.WT) & 0x80), V_FLAG )	
        R.A = T.WT & 0xFF		
        SET_ZN_FLAG(R.A)

    ' SBC (NV----ZC) '
    cdef void SBC(self): 		
        T.WT = -0x100 + R.A - T.DT - (~R.P & C_FLAG) + 0x100    #fix overflow
        TST_FLAG( ((R.A^T.DT) & (R.A^T.WT)&0x80), V_FLAG )
        TST_FLAG( T.WT < 0x100, C_FLAG )	
        R.A = T.WT & 0xFF	
        SET_ZN_FLAG(R.A)'''

    
    ' INC (N-----Z-) '
    cdef void INC(self):			
        T.DT += 1;T.DT &= 0xFF
        SET_ZN_FLAG(T.DT)	
    
    ' INX (N-----Z-) '
    cdef void INX(self) :		
        R.X += 1;R.X &= 0xFF		
        SET_ZN_FLAG(R.X)	
    
    ' INY (N-----Z-) '
    cdef void INY(self):
        R.Y += 1;R.Y &= 0xFF
        SET_ZN_FLAG(R.Y)	
    
    ' DEC (N-----Z-) '
    cdef void DEC(self):			
        T.DT -= 1;T.DT &= 0xFF
        SET_ZN_FLAG(T.DT)	
    
    ' DEX (N-----Z-) '
    cdef void DEX(self) :		
        R.X -= 1;R.X &= 0xFF		
        SET_ZN_FLAG(R.X)	
    
    ' DEY (N-----Z-) '
    cdef void DEY(self):
        R.Y -= 1;R.Y &= 0xFF
        SET_ZN_FLAG(R.Y)

    'AND(N - ----Z -) '
    cdef void AND(self) :
        R.A &= T.DT;
        SET_ZN_FLAG(R.A)

    '*ORA(N - ----Z -)'
    cdef void ORA(self):
        R.A |= T.DT;
        SET_ZN_FLAG(R.A)

    'EOR(N - ----Z -)'
    cdef void EOR(self):
        R.A ^= T.DT;
        SET_ZN_FLAG(R.A)

    '/ *ASL_A(N - ----ZC) * /'
    cdef void ASL_A(self):
        TST_FLAG(R.A & 0x80, C_FLAG)
        R.A <<= 1
        SET_ZN_FLAG(R.A)


    '/ *ASL(N - ----ZC) * /'
    cdef void ASL(self):
        TST_FLAG(T.DT & 0x80, C_FLAG)
        T.DT <<= 1
        SET_ZN_FLAG(T.DT)

    '/ *LSR_A(N - ----ZC) * /'
    cdef void LSR_A(self):			
        self.TST_FLAG(R.A & 0x01, C_FLAG)
        R.A >>= 1
        self.SET_ZN_FLAG(R.A)

    '/ *LSR(N - ----ZC) * /'
    cdef void LSR(self):			
        self.TST_FLAG(T.DT & 0x01, C_FLAG)
        T.DT >>= 1
        self.SET_ZN_FLAG(T.DT)
    '/* ROL_A (N-----ZC) */'
    cdef void ROL_A(self):				
        if( R.P & C_FLAG ):		
            self.TST_FLAG(R.A&0x80,C_FLAG)
            R.A = (R.A<<1)|0x01		
        else:			
            self.TST_FLAG(R.A&0x80,C_FLAG)	
            R.A <<= 1			

        self.SET_ZN_FLAG(R.A);
        
    '/* ROL (N-----ZC) */'
    cdef void ROL(self):				
        if( R.P & C_FLAG ):			
            self.TST_FLAG(T.DT&0x80,C_FLAG)
            T.DT = (T.DT<<1)|0x01		
        else:
            self.TST_FLAG(T.DT&0x80,C_FLAG)
            T.DT <<= 1
            
        self.SET_ZN_FLAG(T.DT)			


    '/* ROR_A (N-----ZC) */'
    cdef void ROR_A(self):				
        if( R.P & C_FLAG ):			
            self.TST_FLAG(R.A&0x01,C_FLAG)	
            R.A = (R.A>>1)|0x80;		
        else:				
            self.TST_FLAG(R.A&0x01,C_FLAG)	
            R.A >>= 1;
        
        self.SET_ZN_FLAG(R.A)			
    
    '/* ROR (N-----ZC) */'
    cdef void ROR(self):					
        if( R.P & C_FLAG ):		
            self.TST_FLAG(T.DT&0x01,C_FLAG)	
            T.DT = (T.DT>>1)|0x80;		
        else :
            self.TST_FLAG(T.DT&0x01,C_FLAG)	
            T.DT >>= 1			
        
        self.SET_ZN_FLAG(T.DT)			

    '/* BIT (NV----Z-) */'
    cdef void BIT(self):					
        self.TST_FLAG( (T.DT&R.A)==0, Z_FLAG )	
        self.TST_FLAG( T.DT&0x80, N_FLAG )		
        self.TST_FLAG( T.DT&0x40, V_FLAG )

    '/* LDA (N-----Z-) */'
    cdef void LDA(self):
        R.A = T.DT; SET_ZN_FLAG(R.A) 
    '/* LDX (N-----Z-) */'
    cdef void LDX(self):
        R.X = T.DT; SET_ZN_FLAG(R.X) 
    '/* LDY (N-----Z-) */'
    cdef void LDY(self):
        R.Y = T.DT; SET_ZN_FLAG(R.Y) 

    '/* STA (--------) */'
    #def	STA(self):        self.DT = R.A; 
    '/* STX (--------) */'
    #def	STX(self):        self.DT = R.X; 
    '/* STY (--------) */'
    #def	STY(self):        self.DT = R.Y;
    '''
    '/* TAX (N-----Z-) */'
    def	TAX(self):
        R.X = R.A; self.SET_ZN_FLAG(R.X) 
    '/* TXA (N-----Z-) */'
    def	TXA(self):
        R.A = R.X; self.SET_ZN_FLAG(R.A) 
    '/* TAY (N-----Z-) */'
    def	TAY(self):
        R.Y = R.A; self.SET_ZN_FLAG(R.Y) 
    '/* TYA (N-----Z-) */'
    def	TYA(self):
        R.A = R.Y; self.SET_ZN_FLAG(R.A) 
    '/* TSX (N-----Z-) */'
    def	TSX(self):
        R.X = R.S; self.SET_ZN_FLAG(R.X) 
    '/* TXS (--------) */'
    def	TXS(self):
        R.S = R.X'''


    '/* CMP (N-----ZC) */'
    cdef void CMP(self): 				
        T.WT = 0x100 + R.A - T.DT			
        #self.TST_FLAG( (self.WT&0x8000)==0, C_FLAG )	
        self.TST_FLAG( (R.A >= T.DT), C_FLAG )	
        self.SET_ZN_FLAG( T.WT & 0xFF)		
    
    '/* CPX (N-----ZC) */'
    cdef void CPX(self):			
        T.WT = 0x100 + R.X - T.DT		
        #self.TST_FLAG( (self.WT&0x8000)==0, C_FLAG )	
        self.TST_FLAG( (R.X >= T.DT), C_FLAG )	
        self.SET_ZN_FLAG( T.WT & 0xFF)		
    
    '/* CPY (N-----ZC) */'
    cdef void CPY(self) :				
        T.WT = 0x100 + R.Y - T.DT		
        #self.TST_FLAG( (self.WT&0x8000)==0, C_FLAG )	
        self.TST_FLAG( (R.Y >= T.DT), C_FLAG )	
        self.SET_ZN_FLAG( T.WT & 0xFF)

    cdef void JMP_ID(self):			
        T.WT = self.OP6502W(R.PC)			
        T.EA = self.RD6502(T.WT)		
        T.WT = (T.WT&0xFF00)|((T.WT+1)&0x00FF)	
        R.PC = T.EA + self.RD6502(T.WT)*0x100		

    cdef void JMP(self):			
        R.PC = self.OP6502W( R.PC )

    cdef void JSR(self):			
        T.EA = self.OP6502W( R.PC )	
        R.PC += 1 			
        self.PUSH( R.PC>>8 )	
        self.PUSH( R.PC&0xFF )	
        R.PC = T.EA;

    cdef void RTS(self):			
        R.PC  = self.POP()		
        R.PC |= self.POP()*0x0100	
        R.PC += 1 			
    
    cdef void RTI(self):		
        R.P   = self.POP() | R_FLAG
        R.PC  = self.POP()
        R.PC |= self.POP()*0x0100

    @property
    def nmibasecount(self):
        return 0

    cdef void DMA(self, unsigned long cycles):
        self.DMA_cycles += cycles
    
    cdef void NMI(self):
        R.INT_pending |= NMI_FLAG
        self.nmicount = 0#self.nmibasecount

    cdef void IRQ(self):
        R.INT_pending |= IRQ_FLAG

    cdef void IRQ_NotPending(self):
        if( not (R.P & I_FLAG) ):
            R.INT_pending |= IRQ_FLAG
    
    cdef inline void SetIRQ(self, INTERRUPT mask):
        R.INT_pending |= mask
    cdef inline void ClrIRQ(self, INTERRUPT mask):
        R.INT_pending &= ~mask
        
    cdef void _NMI(self):		
        self.PUSH( R.PC>>8 )		
        self.PUSH( R.PC&0xFF )		
        self.CLR_FLAG( B_FLAG )		
        self.PUSH( R.P )			
        self.SET_FLAG( I_FLAG )		
        R.PC = self.RD6502W(NMI_VECTOR)	
        #R.INT_pending &= ~NMI_FLAG	
        self.exec_cycles += 7		
    
    cdef void _IRQ(self):			
        #if( not(R.P & I_FLAG) ):
            self.PUSH( R.PC>>8 )		
            self.PUSH( R.PC&0xFF )		
            self.CLR_FLAG( B_FLAG )		
            self.PUSH( R.P )		
            self.SET_FLAG( I_FLAG )	
            R.PC = self.RD6502W(IRQ_VECTOR)
            self.exec_cycles += 7
            #R.INT_pending &= ~IRQ_FLAG	

    cdef void BRK(self):				
        R.PC += 1
        self.PUSH( R.PC>>8 )
        self.PUSH( R.PC&0xFF )
        self.SET_FLAG( B_FLAG )
        self.PUSH( R.P )
        self.SET_FLAG( I_FLAG )
        R.PC = self.RD6502W(IRQ_VECTOR)

    cdef void REL_JUMP(self):		
        T.ET = R.PC
        T.EA = R.PC + <char>T.DT
        R.PC = T.EA
        self.ADD_CYCLE(1)
        self.CHECK_EA()

    cdef void BCC(self):
        if( not (R.P & C_FLAG) ): self.REL_JUMP()
    cdef void BCS(self):
        if(  (R.P & C_FLAG) ): self.REL_JUMP()
    cdef void BNE(self):
        if( not (R.P & Z_FLAG) ): self.REL_JUMP() 
    cdef void BEQ(self):
        if(  (R.P & Z_FLAG) ): self.REL_JUMP()
    cdef void BPL(self):
        if( not (R.P & N_FLAG) ): self.REL_JUMP()
    cdef void BMI(self):
        if(  (R.P & N_FLAG) ): self.REL_JUMP()
    cdef void BVC(self):
        if( not (R.P & V_FLAG) ): self.REL_JUMP() 
    cdef void BVS(self):
        if(  (R.P & V_FLAG) ): self.REL_JUMP() 

    
    #cdef void CLC(self):        R.P &= ~C_FLAG 
    #cdef void CLD(self):        R.P &= ~D_FLAG 
    #cdef void CLI(self):        R.P &= ~I_FLAG 
    #cdef void CLV(self):        R.P &= ~V_FLAG 
    #cdef void SEC(self):        R.P |= C_FLAG 
    #cdef void SED(self):        R.P |= D_FLAG 
    #cdef void SEI(self):        R.P |= I_FLAG

    '// Unofficial'
    def	ANC(self):				
        R.A &= self.DT			
        self.SET_ZN_FLAG( R.A )		
        self.TST_FLAG( R.P&N_FLAG, C_FLAG )

    def	ANE(self):			
        R.A = (R.A|0xEE)&R.X&T.DT
        self.SET_ZN_FLAG( R.A )

    def	ARR(self):				
        T.DT &= R.A			
        R.A = (T.DT>>1)|((R.P&C_FLAG)<<7)	
        self.SET_ZN_FLAG( R.A )			
        self.TST_FLAG( R.A&0x40, C_FLAG )		
        self.TST_FLAG( (R.A>>6)^(R.A>>5), V_FLAG )	
    

    def	ASR(self):			
        T.DT &= R.A			
        self.TST_FLAG( T.DT&0x01, C_FLAG )	
        R.A = T.DT>>1			
        self.SET_ZN_FLAG( R.A )		

    def	DCP(self):			
        T.DT -= 1				
        self.CMP()				
    
    def	DOP(self):				
        R.PC += 1				
    
    def	ISB(self):				
        T.DT += 1				
        self.SBC()				

    def	LAS(self):				
        R.A = R.X = R.S = (R.S & T.DT)	
        self.SET_ZN_FLAG( R.A )		
    
    def	LAX(self):				
        R.A = T.DT			
        R.X = R.A			
        self.SET_ZN_FLAG( R.A )		
    
    def	LXA(self):				
        R.A = R.X = ((R.A|0xEE)&T.DT)	
        self.SET_ZN_FLAG( R.A )		


    def	RLA(self):					
        if( R.P & C_FLAG ) :			
            self.TST_FLAG( T.DT&0x80, C_FLAG )	
            T.DT = (T.DT<<1)|1			
        else:
            self.TST_FLAG( T.DT&0x80, C_FLAG )	
            T.DT <<= 1			

        R.A &= T.DT				
        self.SET_ZN_FLAG( R.A )			
    

    def	RRA(self):				
        if(R.P & C_FLAG ):			
            self.TST_FLAG( T.DT&0x01, C_FLAG )	
            T.DT = (T.DT>>1)|0x80		
        else:				
            self.TST_FLAG( T.DT&0x01, C_FLAG )	
            T.DT >>= 1			
        
        self.ADC()



    def	SAX(self):			
        T.DT = R.A & R.X			

    def	SBX(self):
        T.WT = (R.A&R.X)-T.DT		
        self.TST_FLAG( T.WT < 0x100, C_FLAG )	
        R.X = T.WT&0xFF			
        self.SET_ZN_FLAG( R.X )		

    def	SHA(self):
        T.DT = R.A & R.X & (((T.EA>>8)+1)&0xFF)	

    def	SHS(self):
        R.S = R.A & R.X		
        T.DT = R.S & (((T.EA>>8)+1)&0xFF)	
    

    def	SHX(self):
        T.DT = R.X & (((T.EA>>8)+1)&0xFF)	
    

    def	SHY(self):
        T.DT = R.Y & (((T.EA>>8)+1)&0xFF)	
    

    def	SLO(self):
        self.TST_FLAG( T.DT&0x80, C_FLAG )	
        T.DT <<= 1			
        R.A |= T.DT			
        self.SET_ZN_FLAG( R.A )		
    
    def	SRE(self):
        self.TST_FLAG( T.DT&0x01, C_FLAG )
        T.DT >>= 1			
        R.A ^= T.DT			
        self.SET_ZN_FLAG( R.A )		
    
    def	TOP(self):
        R.PC += 2

    def implied6502(self):
        return


          
        
    cdef INT EXEC6502(self, INT request_cycles):
        cdef long OLD_cycles = self.TOTAL_cycles
        cdef BYTE nmi_request, irq_request
        
        while request_cycles > 0:
            self.exec_cycles = 0

            if (self.DMA_cycles):
                if request_cycles <= self.DMA_cycles:
                    self.DMA_cycles -= request_cycles
                    self.TOTAL_cycles += request_cycles
                    self.MAPPER.Clock( request_cycles )
                    #self.IRQ_NotPending()
                    self.NES.APU.SyncDPCM(self.TOTAL_cycles - OLD_cycles)
                    return self.TOTAL_cycles - OLD_cycles  #execute_exit
                
                else:
                    self.exec_cycles += self.DMA_cycles
                    request_cycles -= self.DMA_cycles
                    self.DMA_cycles = 0
                    
            nmi_request = irq_request = 0
            opcode = self.OP6502(R.PC);
            R.PC += 1

            self.opcode = opcode
            
            if( R.INT_pending ):
                if( R.INT_pending & NMI_FLAG ):
                    nmi_request = 0xFF
                    R.INT_pending &= ~NMI_FLAG
                else:
                    if(R.INT_pending & IRQ_MASK):
                        if (not (R.P & I_FLAG)) and opcode != 0x40:
                            irq_request = 0xFF
                    #self._IRQ();
        
            self.exec_opcode(opcode)

            if nmi_request:
                self._NMI()
            else:
                if irq_request:
                    self._IRQ()
                    
            request_cycles -= self.exec_cycles
            self.TOTAL_cycles += self.exec_cycles

            self.MAPPER.Clock(self.exec_cycles)#:self.IRQ_NotPending()

            
            self.clockticks6502 += self.exec_cycles
            if self.clockticks6502 >= CpuClock:
                self.clockticks6502 -= CpuClock
                
            
        self.NES.APU.SyncDPCM(self.TOTAL_cycles - OLD_cycles)
        return self.TOTAL_cycles - OLD_cycles
            


    cdef inline BYTE OP6502(self,WORD addr):
        return CPU_MEM_BANK[addr>>13][addr&0x1FFF]#self.RD6502(addr)

    cdef inline WORD OP6502W(self,WORD addr):
        return (<WORD*>&CPU_MEM_BANK[addr>>13][addr&0x1FFF])[0]#self.RD6502W(addr)
        
    

        #"DF: reordered the the elif opcode =='s. Made address long (was variant)."
    
    cpdef void reset6502(self):
        
        #R.A = 0; R.X = 0; R.Y = 0;
        R.P = Z_FLAG|R_FLAG;#0x22
        #R.P = Z_FLAG|R_FLAG|I_FLAG #0x26
        R.S = 0xFF
        R.PC = self.RD6502W(RES_VECTOR) #0xFFFC
        print('CPU reset:',RES_VECTOR,R)
        R.INT_pending = 0

        self.STACK = &RAM[0x0100]
        #STACK = &RAM[0][0x0100]


    cdef inline WORD RD6502W(self,WORD address):
        if address < 0x2000:                        # 0x0 - 0x1FFF:
            return (<WORD*>&RAM[address & 0x7FF])[0]
        elif address < 0x8000:# bank > 0x03:                       # 0x2000 - 0x7FFF
            return <WORD>self.RD6502(address) + <WORD>(self.RD6502(address + 1) << 8)
        else:
            return  (<WORD*>&CPU_MEM_BANK[address>>13][address&0x1FFF])[0]

    
    cdef inline BYTE RD6502(self, WORD address):
        if address < 0x2000:                        # 0x0 - 0x1FFF:
            return RAM[address & 0x7FF]
        elif address < 0x8000:# bank > 0x03:                       # 0x2000 - 0x7FFF
            return self.NES.Read(address)
        else:
            return CPU_MEM_BANK[address>>13][address&0x1FFF]
        return CPU_MEM_BANK[address>>13][address&0x1FFF]
        
    cdef void WR6502(self, WORD address, BYTE value):

        if address < 0x2000:
            'Address >=0x0 and Address <=0x1FFF:'
            RAM[address & 0x7FF] = value
        else:
            self.NES.Write(address, value)
            #print hex(Address)
            #print "Write HARD bRK"
    
            
    cdef void WriteReg(self, WORD address, BYTE value):
        pass
        
    

    cdef void exec_opcode(self, BYTE opcode):
        

        '算术运算指令'
        if opcode ==	0x69: # ADC #$??
            self.MR_IM(); ADC();
            self.ADD_CYCLE(2);
        elif opcode ==	0x65: # ADC $??
            self.MR_ZP(); ADC();
            self.ADD_CYCLE(3);
        elif opcode ==	0x75: # ADC $??,X
            self.MR_ZX(); ADC()
            self.ADD_CYCLE(4);
        elif opcode ==	0x6D: # ADC $????
            self.MR_AB(); ADC();
            self.ADD_CYCLE(4);
        elif opcode ==	0x7D: # ADC $????,X
            self.MR_AX(); ADC(); self.CHECK_EA();
            self.ADD_CYCLE(4);
        elif opcode ==	0x79: # ADC $????,Y
            self.MR_AY(); ADC(); self.CHECK_EA();
            self.ADD_CYCLE(4);
        elif opcode ==	0x61: # ADC ($??,X)
            self.MR_IX(); ADC();
            self.ADD_CYCLE(6);
        elif opcode ==	0x71: # ADC ($??),Y
            self.MR_IY(); ADC(); self.CHECK_EA();
            self.ADD_CYCLE(4);
        elif opcode ==	0xE9: # SBC #$??
            self.MR_IM(); SBC();
            self.ADD_CYCLE(2);
        elif opcode ==	0xE5: # SBC $??
            self.MR_ZP(); SBC();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0xF5: # SBC $??,X
            self.MR_ZX(); SBC();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xED: # SBC $????
            self.MR_AB(); SBC();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xFD: # SBC $????,X
            self.MR_AX(); SBC(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xF9: # SBC $????,Y
            self.MR_AY(); SBC(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xE1: # SBC ($??,X)
            self.MR_IX(); SBC();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xF1: # SBC ($??),Y
            self.MR_IY(); SBC(); self.CHECK_EA();
            self.ADD_CYCLE(5);

        elif opcode ==	0xC6: # DEC $??
            self.MR_ZP(); self.DEC();	self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0xD6: # DEC $??,X
            self.MR_ZX(); self.DEC(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xCE: # DEC $????
            self.MR_AB(); self.DEC(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xDE: # DEC $????,X
            self.MR_AX(); self.DEC();self.MW_EA();
            self.ADD_CYCLE(7);
            

        elif opcode ==	0xCA: # DEX
            self.DEX();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x88: # DEY
            self.DEY();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0xE6: # INC $??
            self.MR_ZP(); self.INC(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0xF6: # INC $??,X
            self.MR_ZX(); self.INC(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xEE: # INC $????
            self.MR_AB(); self.INC(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xFE: # INC $????,X
            self.MR_AX(); self.INC(); self.MW_EA();
            self.ADD_CYCLE(7);
            

        elif opcode ==	0xE8: # INX
            self.INX();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xC8: # INY
            self.INY();
            self.ADD_CYCLE(2)
            
            '逻辑运算指令'
        elif opcode ==	0x29: # AND #$??
            self.MR_IM(); self.AND();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x25: # AND $??
            self.MR_ZP(); self.AND();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x35: # AND $??,X
            self.MR_ZX(); self.AND();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x2D: # AND $????
            self.MR_AB(); self.AND();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x3D: # AND $????,X
            self.MR_AX(); self.AND(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x39: # AND $????,Y
            self.MR_AY(); self.AND(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x21: # AND ($??,X)
            self.MR_IX(); self.AND();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x31: # AND ($??),Y
            self.MR_IY(); self.AND(); self.CHECK_EA();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0x0A: # ASL A
            self.ASL_A();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x06: # ASL $??
            self.MR_ZP(); self.ASL(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x16: # ASL $??,X
            self.MR_ZX(); self.ASL(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x0E: # ASL $????
            self.MR_AB(); self.ASL(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x1E: # ASL $????,X
            self.MR_AX(); self.ASL(); self.MW_EA();
            self.ADD_CYCLE(7);
            

        elif opcode ==	0x24: # BIT $??
            self.MR_ZP(); self.BIT();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x2C: # BIT $????
            self.MR_AB(); self.BIT();
            self.ADD_CYCLE(4);
            

        elif opcode ==	0x49: # EOR #$??
            self.MR_IM(); self.EOR();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x45: # EOR $??
            self.MR_ZP(); self.EOR();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x55: # EOR $??,X
            self.MR_ZX(); self.EOR();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x4D: # EOR $????
            self.MR_AB(); self.EOR();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x5D: # EOR $????,X
            self.MR_AX(); self.EOR(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x59: # EOR $????,Y
            self.MR_AY(); self.EOR(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x41: # EOR ($??,X)
            self.MR_IX(); self.EOR();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x51: # EOR ($??),Y
            self.MR_IY(); self.EOR(); self.CHECK_EA();
            self.ADD_CYCLE(5);
            
            '算术指令'
        elif opcode ==	0x4A: # LSR A
            self.LSR_A();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x46: # LSR $??
            self.MR_ZP(); self.LSR(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x56: # LSR $??,X
            self.MR_ZX(); self.LSR(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x4E: # LSR $????
            self.MR_AB(); self.LSR(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x5E: # LSR $????,X
            self.MR_AX(); self.LSR(); self.MW_EA();
            self.ADD_CYCLE(7);
            

        elif opcode ==	0x09: # ORA #$??
            self.MR_IM(); self.ORA();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x05: # ORA $??
            self.MR_ZP(); self.ORA();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x15: # ORA $??,X
            self.MR_ZX(); self.ORA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x0D: # ORA $????
            self.MR_AB(); self.ORA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x1D: # ORA $????,X
            self.MR_AX(); self.ORA(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x19: # ORA $????,Y
            self.MR_AY(); self.ORA(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x01: # ORA ($??,X)
            self.MR_IX(); self.ORA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x11: # ORA ($??),Y
            self.MR_IY(); self.ORA(); self.CHECK_EA();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0x2A: # ROL A
            self.ROL_A();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x26: # ROL $??
            self.MR_ZP(); self.ROL(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x36: # ROL $??,X
            self.MR_ZX(); self.ROL(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x2E: # ROL $????
            self.MR_AB(); self.ROL(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x3E: # ROL $????,X
            self.MR_AX(); self.ROL(); self.MW_EA();
            self.ADD_CYCLE(7);
            

        elif opcode ==	0x6A: # ROR A
            self.ROR_A();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x66: # ROR $??
            self.MR_ZP(); self.ROR(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x76: # ROR $??,X
            self.MR_ZX(); self.ROR(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x6E: # ROR $????
            self.MR_AB(); self.ROR(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x7E: # ROR $????,X
            self.MR_AX(); self.ROR(); self.MW_EA();
            self.ADD_CYCLE(7);
            

        elif opcode ==	0xA9: # LDA #$??
            self.MR_IM(); self.LDA();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xA5: # LDA $??
            self.MR_ZP(); self.LDA();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0xB5: # LDA $??,X
            self.MR_ZX(); self.LDA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xAD: # LDA $????
            self.MR_AB(); self.LDA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xBD: # LDA $????,X
            self.MR_AX(); self.LDA(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xB9: # LDA $????,Y
            self.MR_AY(); self.LDA(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xA1: # LDA ($??,X)
            self.MR_IX(); self.LDA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xB1: # LDA ($??),Y
            self.MR_IY(); self.LDA(); self.CHECK_EA();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0xA2: # LDX #$??
            self.MR_IM(); self.LDX();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xA6: # LDX $??
            self.MR_ZP(); self.LDX();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0xB6: # LDX $??,Y
            self.MR_ZY(); self.LDX();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xAE: # LDX $????
            self.MR_AB(); self.LDX();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xBE: # LDX $????,Y
            self.MR_AY(); self.LDX(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            

        elif opcode ==	0xA0: # LDY #$??
            self.MR_IM(); self.LDY();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xA4: # LDY $??
            self.MR_ZP(); self.LDY();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0xB4: # LDY $??,X
            self.MR_ZX(); self.LDY();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xAC: # LDY $????
            self.MR_AB(); self.LDY();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xBC: # LDY $????,X
            self.MR_AX(); self.LDY(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            

        elif opcode ==	0x85: # STA $??
            self.EA_ZP(); self.STA(); self.MW_ZP();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x95: # STA $??,X
            self.EA_ZX(); self.STA(); self.MW_ZP();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x8D: # STA $????
            self.EA_AB(); self.STA(); self.MW_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x9D: # STA $????,X
            self.EA_AX(); self.STA(); self.MW_EA();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x99: # STA $????,Y
            self.EA_AY(); self.STA(); self.MW_EA();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x81: # STA ($??,X)
            self.EA_IX(); self.STA(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x91: # STA ($??),Y
            self.EA_IY(); self.STA(); self.MW_EA();
            self.ADD_CYCLE(6);
            

        elif opcode ==	0x86: # STX $??
            self.EA_ZP(); self.STX(); self.MW_ZP();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x96: # STX $??,Y
            self.EA_ZY(); self.STX(); self.MW_ZP();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x8E: # STX $????
            self.EA_AB(); self.STX(); self.MW_EA();
            self.ADD_CYCLE(4);
            

        elif opcode ==	0x84: # STY $??
            self.EA_ZP(); self.STY(); self.MW_ZP();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x94: # STY $??,X
            self.EA_ZX(); self.STY(); self.MW_ZP();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x8C: # STY $????
            self.EA_AB(); self.STY(); self.MW_EA();
            self.ADD_CYCLE(4);
            

        elif opcode ==	0xAA: # TAX
            self.TAX();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x8A: # TXA
            self.TXA();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xA8: # TAY
            self.TAY();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x98: # TYA
            self.TYA();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xBA: # TSX
            self.TSX();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x9A: # TXS
            self.TXS();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0xC9: # CMP #$??
            self.MR_IM(); self.CMP();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xC5: # CMP $??
            self.MR_ZP(); self.CMP();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0xD5: # CMP $??,X
            self.MR_ZX(); self.CMP();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xCD: # CMP $????
            self.MR_AB(); self.CMP();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xDD: # CMP $????,X
            self.MR_AX(); self.CMP(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xD9: # CMP $????,Y
            self.MR_AY(); self.CMP(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xC1: # CMP ($??,X)
            self.MR_IX(); self.CMP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xD1: # CMP ($??),Y
            self.MR_IY(); self.CMP(); self.CHECK_EA();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0xE0: # CPX #$??
            self.MR_IM(); self.CPX();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xE4: # CPX $??
            self.MR_ZP(); self.CPX();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0xEC: # CPX $????
            self.MR_AB(); self.CPX();
            self.ADD_CYCLE(4);
            

        elif opcode ==	0xC0: # CPY #$??
            self.MR_IM(); self.CPY();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xC4: # CPY $??
            self.MR_ZP(); self.CPY();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0xCC: # CPY $????
            self.MR_AB(); self.CPY();
            self.ADD_CYCLE(4);
            

        elif opcode ==	0x90: # BCC
            self.MR_IM(); self.BCC();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xB0: # BCS
            self.MR_IM(); self.BCS();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xF0: # BEQ
            self.MR_IM(); self.BEQ();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x30: # BMI
            self.MR_IM(); self.BMI();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xD0: # BNE
            self.MR_IM(); self.BNE();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x10: # BPL
            self.MR_IM(); self.BPL();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x50: # BVC
            self.MR_IM(); self.BVC();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x70: # BVS
            self.MR_IM(); self.BVS();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0x4C: # JMP $????
            self.JMP();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x6C: # JMP ($????)
            self.JMP_ID();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0x20: # JSR
            self.JSR();
            self.ADD_CYCLE(6);
            

        elif opcode ==	0x40: # RTI
            self.RTI();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x60: # RTS
            self.RTS();
            self.ADD_CYCLE(6);
            

        # 
        elif opcode ==	0x18: # CLC
            self.CLC();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xD8: # CLD
            self.CLD();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x58: # CLI
            self.CLI();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xB8: # CLV
            self.CLV();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0x38: # SEC
            self.SEC();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0xF8: # SED
            self.SED();
            self.ADD_CYCLE(2);
            
        elif opcode ==	0x78: # SEI
            self.SEI();
            self.ADD_CYCLE(2);
            

        # STACK
        elif opcode ==	0x48: # PHA
            self.PUSH( R.A );
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x08: # PHP
            self.PUSH( R.P | B_FLAG );
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x68: # PLA (N-----Z-)
            R.A = self.POP();
            self.SET_ZN_FLAG(R.A); # (T_T)
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x28: # PLP
            R.P = self.POP() | R_FLAG;
            self.ADD_CYCLE(4);
            

        # 
        elif opcode ==	0x00: # BRK
            self.BRK();
            self.ADD_CYCLE(7);
            

        elif opcode ==	0xEA: # NOP
            self.ADD_CYCLE(2);
            

        # 
        elif opcode in (0x0B,0x2B): # ANC #$??
        #elif opcode ==	0x2B: # ANC #$??
            self.MR_IM(); self.ANC();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0x8B: # ANE #$??
            self.MR_IM(); self.ANE();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0x6B: # ARR #$??
            self.MR_IM(); self.ARR();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0x4B: # ASR #$??
            self.MR_IM(); self.ASR();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0xC7: # DCP $??
            self.MR_ZP(); self.DCP(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0xD7: # DCP $??,X
            self.MR_ZX(); self.DCP(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xCF: # DCP $????
            self.MR_AB(); self.DCP(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xDF: # DCP $??,X
            self.MR_AX(); self.DCP(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0xDB: # DCP $??,X
            self.MR_AY(); self.DCP(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0xC3: # DCP ($??,X)
            self.MR_IX(); self.DCP(); self.MW_EA();
            self.ADD_CYCLE(8);
            
        elif opcode ==	0xD3: # DCP ($??),Y
            self.MR_IY(); self.DCP(); self.MW_EA();
            self.ADD_CYCLE(8);
            

        elif opcode ==	0xE7: # ISB $??
            self.MR_ZP(); self.ISB(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0xF7: # ISB $??,X
            self.MR_ZX(); self.ISB(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0xEF: # ISB $????
            self.MR_AB(); self.ISB(); self.MW_EA();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0xFF: # ISB $????,X
            self.MR_AX(); self.ISB(); self.MW_EA();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0xFB: # ISB $????,Y
            self.MR_AY(); self.ISB(); self.MW_EA();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0xE3: # ISB ($??,X)
            self.MR_IX(); self.ISB(); self.MW_EA();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0xF3: # ISB ($??),Y
            self.MR_IY(); self.ISB(); self.MW_EA();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0xBB: # LAS $????,Y
            self.MR_AY(); self.LAS(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            


        elif opcode ==	0xA7: # LAX $??
            self.MR_ZP(); self.LAX();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0xB7: # LAX $??,Y
            self.MR_ZY(); self.LAX();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xAF: # LAX $????
            self.MR_AB(); self.LAX();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xBF: # LAX $????,Y
            self.MR_AY(); self.LAX(); self.CHECK_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0xA3: # LAX ($??,X)
            self.MR_IX(); self.LAX();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0xB3: # LAX ($??),Y
            self.MR_IY(); self.LAX(); self.CHECK_EA();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0xAB: # LXA #$??
            self.MR_IM(); self.LXA();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0x27: # RLA $??
            self.MR_ZP(); self.RLA(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x37: # RLA $??,X
            self.MR_ZX(); self.RLA(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x2F: # RLA $????
            self.MR_AB(); self.RLA(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x3F: # RLA $????,X
            self.MR_AX(); self.RLA(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0x3B: # RLA $????,Y
            self.MR_AY(); self.RLA(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0x23: # RLA ($??,X)
            self.MR_IX(); self.RLA(); self.MW_EA();
            self.ADD_CYCLE(8);
            
        elif opcode ==	0x33: # RLA ($??),Y
            self.MR_IY(); self.RLA(); self.MW_EA();
            self.ADD_CYCLE(8);
            

        elif opcode ==	0x67: # RRA $??
            self.MR_ZP(); self.RRA(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x77: # RRA $??,X
            self.MR_ZX(); self.RRA(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x6F: # RRA $????
            self.MR_AB(); self.RRA(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x7F: # RRA $????,X
            self.MR_AX(); self.RRA(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0x7B: # RRA $????,Y
            self.MR_AY(); self.RRA(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0x63: # RRA ($??,X)
            self.MR_IX(); self.RRA(); self.MW_EA();
            self.ADD_CYCLE(8);
            
        elif opcode ==	0x73: # RRA ($??),Y
            self.MR_IY(); self.RRA(); self.MW_EA();
            self.ADD_CYCLE(8);
            

        elif opcode ==	0x87: # SAX $??
            self.MR_ZP(); self.SAX(); self.MW_ZP();
            self.ADD_CYCLE(3);
            
        elif opcode ==	0x97: # SAX $??,Y
            self.MR_ZY(); self.SAX(); self.MW_ZP();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x8F: # SAX $????
            self.MR_AB(); self.SAX(); self.MW_EA();
            self.ADD_CYCLE(4);
            
        elif opcode ==	0x83: # SAX ($??,X)
            self.MR_IX(); self.SAX(); self.MW_EA();
            self.ADD_CYCLE(6);
            

        elif opcode ==	0xCB: # SBX #$??
            self.MR_IM(); self.SBX();
            self.ADD_CYCLE(2);
            

        elif opcode ==	0x9F: # SHA $????,Y
            self.MR_AY(); self.SHA(); self.MW_EA();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x93: # SHA ($??),Y
            self.MR_IY(); self.SHA(); self.MW_EA();
            self.ADD_CYCLE(6);
            

        elif opcode ==	0x9B: # SHS $????,Y
            self.MR_AY(); self.SHS(); self.MW_EA();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0x9E: # SHX $????,Y
            self.MR_AY(); self.SHX(); self.MW_EA();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0x9C: # SHY $????,X
            self.MR_AX(); self.SHY(); self.MW_EA();
            self.ADD_CYCLE(5);
            

        elif opcode ==	0x07: # SLO $??
            self.MR_ZP(); self.SLO(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x17: # SLO $??,X
            self.MR_ZX(); self.SLO(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x0F: # SLO $????
            self.MR_AB(); self.SLO(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x1F: # SLO $????,X
            self.MR_AX(); self.SLO(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0x1B: # SLO $????,Y
            self.MR_AY(); self.SLO(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0x03: # SLO ($??,X)
            self.MR_IX(); self.SLO(); self.MW_EA();
            self.ADD_CYCLE(8);
            
        elif opcode ==	0x13: # SLO ($??),Y
            self.MR_IY(); self.SLO(); self.MW_EA();
            self.ADD_CYCLE(8);
            

        elif opcode ==	0x47: # SRE $??
            self.MR_ZP(); self.SRE(); self.MW_ZP();
            self.ADD_CYCLE(5);
            
        elif opcode ==	0x57: # SRE $??,X
            self.MR_ZX(); self.SRE(); self.MW_ZP();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x4F: # SRE $????
            self.MR_AB(); self.SRE(); self.MW_EA();
            self.ADD_CYCLE(6);
            
        elif opcode ==	0x5F: # SRE $????,X
            self.MR_AX(); self.SRE(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0x5B: # SRE $????,Y
            self.MR_AY(); self.SRE(); self.MW_EA();
            self.ADD_CYCLE(7);
            
        elif opcode ==	0x43: # SRE ($??,X)
            self.MR_IX(); self.SRE(); self.MW_EA();
            self.ADD_CYCLE(8);
            
        elif opcode ==	0x53: # SRE ($??),Y
            self.MR_IY(); self.SRE(); self.MW_EA();
            self.ADD_CYCLE(8);
            

        elif opcode ==	0xEB: # SBC #$?? (Unofficial)
            self.MR_IM(); self.SBC();
            self.ADD_CYCLE(2);
            

        #elif opcode ==	0x1A: # NOP (Unofficial)
        #elif opcode ==	0x3A: # NOP (Unofficial)
        #elif opcode ==	0x5A: # NOP (Unofficial)
        #elif opcode ==	0x7A: # NOP (Unofficial)
        #elif opcode ==	0xDA: # NOP (Unofficial)
        #elif opcode ==	0xFA: # NOP (Unofficial)
        elif opcode in (0x1A,0x3A,0x5A,0x7A,0xDA,0xFA): 
                self.ADD_CYCLE(2);
            
        #elif opcode ==	0x80: # DOP (CYCLES 2)
        #elif opcode ==	0x82: # DOP (CYCLES 2)
        #elif opcode ==	0x89: # DOP (CYCLES 2)
        #elif opcode ==	0xC2: # DOP (CYCLES 2)
        #elif opcode ==	0xE2: # DOP (CYCLES 2)
        elif opcode in (0x80,0x82,0x89,0xC2,0xE2): 
            R.PC += 1
            self.ADD_CYCLE(2)
            
        #elif opcode ==	0x04: # DOP (CYCLES 3)
        #elif opcode ==	0x44: # DOP (CYCLES 3)
        #elif opcode ==	0x64: # DOP (CYCLES 3)
        elif opcode in (0x04,0x44,0x64): 
            R.PC += 1
            self.ADD_CYCLE(3);
            
        #elif opcode ==	0x14: # DOP (CYCLES 4)
        #elif opcode ==	0x34: # DOP (CYCLES 4)
        #elif opcode ==	0x54: # DOP (CYCLES 4)
        #elif opcode ==	0x74: # DOP (CYCLES 4)
        #elif opcode ==	0xD4: # DOP (CYCLES 4)
        #elif opcode ==	0xF4: # DOP (CYCLES 4)
        elif opcode in (0x14,0x34,0x54,0x74,0xD4,0xF4): 
            R.PC += 1
            self.ADD_CYCLE(4);
            
        #elif opcode ==	0x0C: # TOP
        #elif opcode ==	0x1C: # TOP
        #elif opcode ==	0x3C: # TOP
        #elif opcode ==	0x5C: # TOP
        #elif opcode ==	0x7C: # TOP
        #elif opcode ==	0xDC: # TOP
        #elif opcode ==	0xFC: # TOP
        elif opcode in (0x0C,0x1C,0x3C,0x5C,0x7C,0xDC,0xFC): 
            R.PC += 2;
            self.ADD_CYCLE(4);
            
            
        #elif opcode ==	0x02:  /* JAM */
        #elif opcode ==	0x12:  /* JAM */
        #elif opcode ==	0x22:  /* JAM */
        #elif opcode ==	0x32:  /* JAM */
        #elif opcode ==	0x42:  /* JAM */
        #elif opcode ==	0x52:  /* JAM */
        #elif opcode ==	0x62:  /* JAM */
        #elif opcode ==	0x72:  /* JAM */
        #elif opcode ==	0x92:  /* JAM */
        #elif opcode ==	0xB2:  /* JAM */
        #elif opcode ==	0xD2:  /* JAM */
        #elif opcode ==	0xF2:  /* JAM */ 
        elif opcode in (0x02,0x12,0x22,0x32,0x42,0x52,0x62,0x72,0x92,0xB2,0xD2,0xF2): 
            R.PC -= 1;
            self.ADD_CYCLE(4);

cdef void SET_ZN_FLAG(WORD A):
    R.P &= ~(Z_FLAG|N_FLAG)
    R.P |= ZN_Table[A & 0xFF]
    
cdef void TST_FLAG(BYTE F, BYTE V):
    R.P &= ~(V);
    if (F):R.P |= V

    
' This is where all 6502 instructions are kept.'
' ADC (NV----ZC) '
cdef void ADC():
    T.WT = R.A + T.DT + (R.P & C_FLAG)      #fix overflow
    TST_FLAG( (T.WT > 0xFF), C_FLAG )	
    TST_FLAG( ((~(R.A^T.DT)) & (R.A ^ T.WT) & 0x80), V_FLAG )	
    R.A = T.WT & 0xFF		
    SET_ZN_FLAG(R.A)

' SBC (NV----ZC) '
cdef void SBC(): 		
    T.WT = R.A - T.DT - (~R.P & C_FLAG)    #fix overflow
    TST_FLAG( ((R.A^T.DT) & (R.A^T.WT)&0x80), V_FLAG )
    TST_FLAG( (T.WT < 0x100), C_FLAG )	
    R.A = T.WT & 0xFF	
    SET_ZN_FLAG(R.A)        

cdef void SetIRQ(BYTE mask):
    R.INT_pending |= mask
cdef void ClrIRQ(BYTE mask):
    R.INT_pending &= ~mask