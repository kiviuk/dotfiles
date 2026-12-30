#!/bin/bash

# Find dead panes, if any exist:
echo "Dead panes:"
tmux list-panes -a -F '#{session_name}|#{window_index}.#{pane_index}|dead=#{pane_dead}|#{pane_current_command}|# {pane_title}' | awk -F'|' '$3=="dead=1"'
