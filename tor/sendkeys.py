#!/usr/bin/env python3
"""Type text into the QEMU guest console via the HMP monitor socket (sendkey)."""
import socket, sys, time
SOCK = sys.argv[1]; text = sys.argv[2].encode().decode('unicode_escape')
names = {' ':'spc','\n':'ret','-':'minus','=':'equal','.':'dot',',':'comma','/':'slash',
 ';':'semicolon',"'":'apostrophe','[':'bracket_left',']':'bracket_right','\\':'backslash','`':'grave_accent'}
shifted = {'_':'minus','+':'equal','>':'dot','<':'comma','?':'slash',':':'semicolon','"':'apostrophe',
 '{':'bracket_left','}':'bracket_right','|':'backslash','~':'grave_accent','!':'1','@':'2','#':'3',
 '$':'4','%':'5','^':'6','&':'7','*':'8','(':'9',')':'0'}
s = socket.socket(socket.AF_UNIX); s.connect(SOCK); time.sleep(0.2); s.recv(65536)
for c in text:
    if c in names: k = names[c]
    elif c in shifted: k = 'shift-' + shifted[c]
    elif c.isupper(): k = 'shift-' + c.lower()
    else: k = c
    s.send(f'sendkey {k}\n'.encode()); time.sleep(0.03)
time.sleep(0.3); s.close()
