#!/usr/bin/env python3
import socket, struct, sys, time
# rstclients.py PORT N_RST [PAUSE]: N clients that connect and close with an RST (SO_LINGER {1,0}),
# then one normal client that must be accepted. PAUSE: seconds between connect and RST.
port, n = int(sys.argv[1]), int(sys.argv[2]); pause = float(sys.argv[3]) if len(sys.argv) > 3 else 0
for i in range(n):
    s = socket.create_connection(("127.0.0.1", port))
    if pause: time.sleep(pause)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); s.close()
    time.sleep(0.05)
time.sleep(1)
s = socket.create_connection(("127.0.0.1", port), timeout=10); s.close()
print(f"sent {n} RST clients and 1 normal client to {port}")
