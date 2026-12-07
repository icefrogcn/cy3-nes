# Cython3-nes
NES(FC) Emulator in Python 3.12.2

#features
1. cpu6502 running
2. Limited graphics
3. Limited sound support（ch0-4）
4. 1P control
Player1   B   A  SE  ST  UP  DN  LF  RT  BBB AAA
P1_PAD   'k','j','v','b','w','s','a','d','i','u'
5. interpreted way to implement the instructions too slow. 
6. support MAPPER in mapper...

#performance
None


#environment
Python 3.12.2
Cython 3.0.8
opencv-python   4.9.0.80
keyboard        0.13.5
python-rtmidi   1.5.8
pyglet   2.0.18
pywin32 308

#reference
VirtuaNES
basicNES
NESTER

python setup.py build_ext --inplace
jupyter lab