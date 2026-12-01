#!/bin/bash
# Run on your Linux server (VPS). Open UDP port 7777 in the firewall.
chmod +x ./RunSpeedServer.x86_64
./RunSpeedServer.x86_64 --headless -- --server --port=7777
