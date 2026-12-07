# -*- coding: UTF-8 -*-
import os,shutil,re
import traceback

import time

import datetime
import threading
import multiprocessing

import asyncio
import tkinter as tk
from tkinter import ttk

from numba import njit
from numba import uint8,uint16,uint32,uint64,float32
from numba.experimental import jitclass
import numpy as np
import numba as nb

import pyglet
from pyglet.window import key

import keyboard
import cv2


#自定义类
from deco import *
from wrfilemod import read_file_to_array


from nes import NES
from mmu import LoadROM,MemoryInitial
from rom import ROMHOUSE

from apu import SaveSounds

# 当前运行的 NES 实例，供 SCREEN 的定时回调使用
nes = None

class SCREEN(pyglet.window.Window):

    isDraw:uint8
    pad1bit:uint16
    interval:float32
    PowerON:uint8
    
    def __init__(self,nes):
        super().__init__(width=256, height=240, visible=True,vsync = False)
        self.label = pyglet.text.Label('pyNES')
        self.NES = nes
        self.pad1bit = 0

        self.fps_display = pyglet.window.FPSDisplay(self)
            #Player1   B     A     SE    ST    UP    DN    LF    RT    BBB   AAA
        self.P1_PAD = [key.K,key.J,key.V,key.B,key.W,key.S,key.A,key.D,key.I,key.U]

        self.interval = 0.00
        self.PowerON = 0
        #self.mixerRender = MixerOutRender(self.NES.APU,1.0/59.94)
        self.MixerRenderData = self.NES.APU.MixerRenderData()
        pyglet.clock.schedule_interval(self.update, 1.0/60.0)
        #global DSBUFFERDESC
        #DSBUFFERDESC = InitialBuffer(int(nes.APU.bufferSize)*2)

        self.soundctrl = 0
        self.isDraw = 0xFF

        print('HARDWARE Ready')

        
    def update(self,event):
        if self.PowerON:
            #t = time.time()
            #print('NEXT F')
            #f = next(self.nesrun, self.isDraw)
            self.NES.run(self.isDraw)
            #print(f)
            #SaveSounds(self.NES)
            self.JOYPAD_CHK()
            #print(self.NES.R)
            #print(np.asarray(nes.APU.ChannelStatus))
            #print(np.asarray(nes.APU.MMU.ChannelWrite))
            #print(np.asarray(nes.APU.SoundStatus))
            #print(np.asarray(nes.APU.MMU.SoundWrite))
            #print(np.asarray(nes.APU.Sound))
            #print(np.asarray(nes.PPU.reg.LOOPY()))
            
            self.NES.APU.SoundPlay()
            #playsound(self.NES.APU,event)
            
            #MixerOut(self.NES.APU,event).play()
            #next(self.mixerRender).play()
            self.NES.APU.interval = event
            #self.NES.APU.interval = event#1/60.0
            #next(self.MixerRenderData)
            #print(np.asarray(nes.APU.SoundBuffer))
            #DSBUFFERDESC.Update(0, nes.APU.SoundBuffer())
            #DSBUFFERDESC.SetCurrentPosition(0)
            #DSBUFFERDESC.Play(1)


        
    def on_key_press(self, symbol, modifiers):
        for i,k in enumerate(self.P1_PAD):
            if symbol == k:
                self.pad1bit |= 1 << i

        if symbol == key.P:
            print(np.asarray(memoryview(self.NES.PPU.reg.PPUCTRL)))
            print(np.asarray(memoryview(self.NES.PPU.Palettes)))
            #print(np.asarray(memoryview(nes.PPU.SPRAM)))
        
        if modifiers & key.MOD_CTRL:
            self.ch_ctrl(symbol, modifiers)
        
    def on_key_release(self, symbol, modifiers):
        for i,k in enumerate(self.P1_PAD):
            if symbol == k:
                self.pad1bit &= ~(1 << i)
                
        if symbol == key.P:
            pass
            #self.run()
            
        if symbol == key.R:
            if self.PowerON == 1:
                self.reset()
            
        if symbol == key._0:
            print('POWER OFF')
            self.PowerON = 0
            pyglet.app.exit()

    def ch_ctrl(self,symbol, modifiers):
        if symbol == key._1:
            nes.APU.m_bMute[1] ^= 1
        if symbol == key._2:
            nes.APU.m_bMute[2] ^= 1
        if symbol == key._3:
            nes.APU.m_bMute[3] ^= 1
        if symbol == key._4:
            nes.APU.m_bMute[4] ^= 1
        if symbol == key._5:
            nes.APU.m_bMute[5] ^= 1
        print('music ctrl:',self.soundctrl,np.asarray(nes.APU.m_bMute))
        
    def JOYPAD_CHK(self):
        self.NES.JOYPAD.padbitsync[0] = self.pad1bit
        self.NES.JOYPAD.SyncSub()
        
    def on_draw(self):
        if self.isDraw:
            self.clear()
            #pyglet.image.ImageData(256,240,'BGR', nes.PPU.lpScreenblit()).blit(0,0)
            pyglet.image.ImageData(256,240,'RGB', np.asarray(nes.PPU.m_lpScreenblit()).ctypes.data).blit(0,0)
            #pyglet.image.ImageData(256,240,'R', np.asarray(nes.PPU.m_lpScreen()).ctypes.data).blit(0,0)
            #pyglet.image.ImageData(256,240,'R', nes.PPU.lpScreen()).blit(0,0)

            cv2.imshow("Pal", np.asarray(self.NES.PPU.PalBuffer)[:,:,::-1])
            #cv2.imshow("SP", np.asarray(nes.PPU.SPBuffer))
            #cv2.imshow("Nametable", np.asarray(nes.PPU.NTBuffer)[:,:,::-1])
            cv2.waitKey(1)

        #DSBUFFERDESC.Update(0, memoryview(nes.APU.SoundBuffer()).tobytes())

        self.fps_display.draw()

    def reset(self):
        print('RESET HARDWARE')
        self.PowerON = 0
        #self.NES.PowerON()
        #self.nesrun = nes.run(self.isDraw)
        #self.update(1)
        self.PowerON = 1

    def on_close(self):
        """关闭游戏窗口时停声音、解绑定时器并关闭调试画面，回到 ROM 列表。"""
        print('GAME WINDOW CLOSED')
        self.PowerON = 0
        pyglet.clock.unschedule(self.update)
        try:
            self.NES.APU.SoundStop()
        except Exception as exc:
            print('SoundStop failed:', exc)
        cv2.destroyAllWindows()
        super().on_close()
        
    def run(self):
        if self.PowerON == 0:
            self.reset()
            self.PowerON = 1
            #DSBUFFERDESC.Play(1)
            pyglet.app.run()
         
def run_cv2():
    f = 1/60.0
    while True:
        t1 = time.time()
        nes.run(0xFF)
        cv2.imshow("Main", np.flipud(np.frombuffer(nes.PPU.m_lpScreenblit(),dtype = np.uint8).reshape(240,256,3)[:,:,::-1]))
        cv2.imshow("Pal", np.asarray(nes.PPU.PalBuffer)[:,:,::-1])
        #cv2.imshow("SP", np.asarray(nes.PPU.SPBuffer))
        t2 = int((f - (time.time() - t1))*1000)-3
        #print(time.time() - t1,int(t2*1000))
        cv2.waitKey(t2 if t2 >0 else 1)

    
def ctrl_chk():

    if keyboard.is_pressed('0'):
        print ("turnoff")
        stopmidi(con.NES.APU)
        return 0
    elif keyboard.is_pressed('9'):
        pass
        con.NES.PPU.showNT ^= 1
        cv2.imshow("Nametable", np.zeros((720,768,3),np.uint8))
        cv2.waitKey(1)
    elif keyboard.is_pressed('8'):
        con.NES.PPU.showPT ^= 1 
        cv2.imshow("PatternTable", np.zeros((128, 384, 3),np.uint8))
        cv2.waitKey(1)

    return 1
    

@njit
def paintBuffer(FrameBuffer,Pal,Palettes):
    [rows, cols] = FrameBuffer.shape
    img = np.zeros((rows, cols,3),np.uint8)
    for i in range(rows):
        for j in range(cols):
            img[i, j] = Pal[Palettes[FrameBuffer[i, j]]]
    return img
    




def _scan_roms_mapper():
    """返回 [序号, 文件名, mapper]；优先用 rom.pyx 编译好的快速扫描。"""
    try:
        return ROMHOUSE.get_roms_mapper_fast(ROMHOUSE.roms_list())
    except (AttributeError, TypeError, OSError):
        # 兼容还没重新编译 rom.pyx 的环境
        roms_info = []
        for i, name in enumerate(ROMHOUSE.roms_list()):
            path = os.path.join(ROMHOUSE.ROMS_DIR, name)
            try:
                with open(path, 'rb') as f:
                    header = f.read(8)
                if len(header) < 8:
                    mapper = -1
                else:
                    mapper = ((header[6] & 0xF0) >> 4) | (header[7] & 0xF0)
            except OSError:
                mapper = -1
            roms_info.append([i, name, mapper])
        return roms_info


def _load_path_for_compiled_rom(filename):
    """rom.ROM.insertCARD 用 split('//') 取卡带名，Windows 反斜杠路径需要转换。"""
    return filename.replace('\\', '/').replace(':/', '://', 1)


def _load_cheat_codes(filename):
    cheat_file = '%s.txt' % filename[:-4]
    codes = []
    if os.path.exists(cheat_file):
        for item in bytearray(read_file_to_array(cheat_file)).decode('utf8', 'ignore').split('\n'):
            if '#' in item:
                parts = item.split()
                if len(parts) > 1:
                    codes.append(parts[1])
        print('CheatCode File Found...Loading')
    else:
        print('CheatCode File Not Found...')
    return codes


class RomChooser:
    """ROM 选择窗口：双击直接运行；控制台继续保留调试输出。"""

    def __init__(self, on_launch):
        self.on_launch = on_launch
        self.roms_info = []

        self.root = tk.Tk()
        self.root.title('pyNES - 选择 ROM（双击运行）')
        self.root.geometry('760x520')
        self.root.minsize(560, 360)

        tree_frame = ttk.Frame(self.root)
        tree_frame.pack(fill=tk.BOTH, expand=True, padx=8, pady=(8, 4))

        self.tree = ttk.Treeview(
            tree_frame,
            columns=('no', 'name', 'mapper'),
            show='headings',
            selectmode='browse',
        )
        self.tree.heading('no', text='#')
        self.tree.heading('name', text='ROM')
        self.tree.heading('mapper', text='Mapper')
        self.tree.column('no', width=60, anchor=tk.CENTER, stretch=tk.NO)
        self.tree.column('name', width=560, anchor=tk.W)
        self.tree.column('mapper', width=90, anchor=tk.CENTER, stretch=tk.NO)

        scrollbar = ttk.Scrollbar(tree_frame, orient=tk.VERTICAL, command=self.tree.yview)
        self.tree.configure(yscrollcommand=scrollbar.set)
        self.tree.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        scrollbar.pack(side=tk.RIGHT, fill=tk.Y)

        self.tree.bind('<Double-Button-1>', self._on_double_click)
        self.tree.bind('<Return>', lambda event: self._launch_selected())
        self.root.bind('<F5>', lambda event: self.refresh())
        self.root.bind('<Escape>', lambda event: self.root.quit())

        button_frame = ttk.Frame(self.root)
        button_frame.pack(fill=tk.X, padx=8, pady=(4, 8))
        self.status = tk.StringVar(value='')
        ttk.Label(button_frame, textvariable=self.status, anchor=tk.W).pack(
            side=tk.LEFT, fill=tk.X, expand=True
        )
        ttk.Button(button_frame, text='退出', command=self.root.quit).pack(side=tk.RIGHT)
        ttk.Button(button_frame, text='刷新', command=self.refresh).pack(side=tk.RIGHT, padx=(4, 0))
        ttk.Button(button_frame, text='运行', command=self._launch_selected).pack(
            side=tk.RIGHT, padx=(4, 0)
        )

        self.refresh()

    def refresh(self):
        started = time.perf_counter()
        self.roms_info = _scan_roms_mapper()
        self.tree.delete(*self.tree.get_children())
        for no, name, mapper in self.roms_info:
            self.tree.insert('', tk.END, values=(no, name, mapper))
        elapsed = time.perf_counter() - started
        self.status.set(
            '%d 个 ROM，扫描 %.3f 秒；双击运行，调试信息见控制台' % (len(self.roms_info), elapsed)
        )

    def _selected_index(self):
        selected = self.tree.selection()
        if not selected:
            return None
        values = self.tree.item(selected[0], 'values')
        if not values:
            return None
        try:
            return int(values[0])
        except (TypeError, ValueError):
            return None

    def _on_double_click(self, event):
        row = self.tree.identify_row(event.y)
        if row:
            self.tree.selection_set(row)
        self._launch_selected()

    def _launch_selected(self):
        index = self._selected_index()
        if index is None or index < 0 or index >= len(self.roms_info):
            print('请先选择一个 ROM')
            return
        name = self.roms_info[index][1]
        self.root.withdraw()
        try:
            self.on_launch(name)
        finally:
            self.root.deiconify()
            self.root.lift()
            self.refresh()

    def run(self):
        print('ROM 选择窗口已启动：双击运行，关闭游戏窗口后回到列表。')
        self.root.mainloop()


def _launch_rom(name):
    """加载并运行指定 ROM；游戏窗口关闭后清理状态。"""
    global nes
    rom_path = os.path.join(ROMHOUSE.ROMS_DIR, name)
    print('Loading:', rom_path)
    try:
        nes = NES()
        nes.NES(_load_path_for_compiled_rom(rom_path))
        cheats = _load_cheat_codes(rom_path)
        print('CheatCode:', cheats)
    except Exception:
        traceback.print_exc()
        nes = None
        return

    screen = None
    try:
        screen = SCREEN(nes)
        screen.CheatCode = cheats
        screen.run()
    except Exception:
        traceback.print_exc()
    finally:
        if screen is not None:
            try:
                pyglet.clock.unschedule(screen.update)
            except Exception:
                pass
            try:
                if not screen.has_exit:
                    screen.close()
            except Exception:
                pass
        if nes is not None:
            try:
                nes.APU.SoundStop()
            except Exception:
                pass
        cv2.destroyAllWindows()
        nes = None
        print('游戏窗口已关闭，返回 ROM 选择界面')


def run():
    RomChooser(_launch_rom).run()

class Player(pyglet.window.Window):
    def __init__(self):
        super().__init__(width=256, height=240, visible=True,vsync = False)

        self.musicdata = None


             
        self.frames = 0
        self.ch = 0
        self.f = 0

        self.soundctrl = 0
        
    def update(self,event):
        try:
            pass

            
        except Exception as e:
            print(e)
            
        
        
    def on_draw(self):
        pass
        #DSBUFFERDESC.Update(0, bytes(next(self.mixerRenderData)))
        #self.fps_display.draw()


    def on_key_press(self, symbol, modifiers):
        if symbol == key.M:
            self.soundctrl ^= 0xFF
        
        if self.soundctrl:
            self.ch_ctrl(symbol, modifiers)

        if symbol == key.R:
            pass
        if symbol == key.P:
            ROMHOUSE.show_choose(_scan_roms_mapper())
            gn = input("choose a number: ")
            print (gn)
            #if gn == 999:
            #    break
            #if not int(gn) <= len(ROMHOUSE.roms_list):
            #    continue
            #fc.debug = True
            #con.LoadROM(ROMHOUSE.ROMS_DIR + ROMHOUSE.roms_list[int(gn)])
            #con.LoadCheatCode(ROMHOUSE.ROMS_DIR + ROMHOUSE.roms_list[int(gn)])
            #print (con.CheatCode)

    def ch_ctrl(self,symbol, modifiers):
        print('music ctrl:',self.soundctrl)
    
    def run(self):
        
        print('Playing')
        
        pyglet.app.run()
            

if __name__ == '__main__':

    #run(debug = True)
    #ROMHOUSE.ROMS_DIR = os.getcwd()+ '\\roms\\'
    #nesjit.NES
    #con = CONSLOE(1, 1)
    #con.initHW()
    #player = Player()
    #player.run()
    
    run()
        










        
