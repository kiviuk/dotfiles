#!/bin/bash

env -u TMUX -u TMUX_PANE setsid -f /usr/bin/ghostty -e /usr/bin/tmux attach-session -t=77
