#!/bin/sh
set -eu
sudo /bin/rm -rf /Library/Audio/Plug-Ins/HAL/SonyBridgeAudio.driver
sudo /usr/bin/killall coreaudiod 2>/dev/null || true
echo "Removed SonyBridgeAudio.driver and restarted coreaudiod."
