#!/bin/bash

mpv --shuffle --loop-playlist=inf --volume=50 --input-ipc-server=/tmp/mpv-socket $HOME/Music/*.mp3
