#!/usr/bin/env bash

# This script is used to get the current monitor and workspace information from Hyprland.
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /run/user/1000/hypr | head -n1)

echo "$HYPRLAND_INSTANCE_SIGNATURE"
# 11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947_1798791457_1229426582

hyprctl workspaces -j | jq -c '.[] | {id,name,monitor,windows,lastwindow,active}'
# {"id":1,"name":"1","monitor":"HDMI-A-1","windows":2,"lastwindow":"0x5648a84bc6e0","active":null}
# {"id":2,"name":"2","monitor":"eDP-1","windows":0,"lastwindow":"0x0","active":null}

hyprctl clients -j | jq -c '.[] | {class,title,workspace:(.workspace.name //
 .workspace.id),monitor,address,floating,pid}'
# {"class":"helium","title":"Flowistry - Helping Rust Developers See Data Dependencies in the IDE (Will Crichton, August 2023) - YouTube - Helium","workspace":"1","monitor":0,"address":"0x5648a87abca0","floating":false,"pid":4094658}
# {"class":"com.mitchellh.ghostty","title":"Pi-Bolt - bin","workspace":"1","monitor":0,"address":"0x5648a84bc6e0","floating":false,"pid":4094807}

hyprctl monitors -j | jq -c '.[] | {name,activeWorkspace:(.activeWorkspace.name //
 .activeWorkspace.id),specialWorkspace,disabled,dpmsStatus,focused,width,height,scale}'
# {"name":"HDMI-A-1","activeWorkspace":"1","specialWorkspace":{"address":"","type":"","name":""},"disabled":false,"dpmsStatus":true,"focused":true,"width":1920,"height":1080,"scale":1}
# {"name":"eDP-1","activeWorkspace":"2","specialWorkspace":{"address":"","type":"","name":""},"disabled":false,"dpmsStatus":true,"focused":false,"width":1920,"height":1080,"scale":1.5}
