# Hex descriptor leakage bandaid

This helper keeps the Hex voice application available until a Hex update repairs the descriptor leak. It is small on purpose. You can remove it after the leak is gone.

A file descriptor is a handle to an open file. A keymap is a table for key codes and characters. A soft limit is the active limit of a running process.

## The problem

On Wayland, the desktop sends keymaps to Hex. A background Rune Wayland client in Hex does not close the keymap descriptors. Each keymap update leaks one descriptor. Each `wtype` command can cause four keymap updates.

The running Hex process has a soft limit of 1024 file descriptors. When the leak gets to this limit, the local API, the audio feedback, and the window can fail.

## What the helper does

The helper measures the number of Hex file descriptors for deleted files in `/dev/shm`. If the number is 700 or more, the helper restarts the user service `hex.service`. The restart removes all leaked descriptors. If the number is less than 700, the helper does nothing.

This helper is a temporary workaround. It does not repair the leak.

## Installed files

- `/home/mobe/bin/hex-descriptor-leakage-bandaid/hex-descriptor-leakage-bandaid.sh`: the script.
- `/home/mobe/.config/systemd/user/hex-descriptor-leakage-bandaid.service`: the service.
- `/home/mobe/.config/systemd/user/hex-descriptor-leakage-bandaid.timer`: the timer.
- `/home/mobe/bin/hex-descriptor-leakage-bandaid/README.md`: this readme.

## Timer operation

The timer starts the service once a day at 00:00 local time. The service starts the script. The timer uses `Persistent=true`. If the system is off at 00:00, the timer starts the service after the system starts again or wakes from sleep.

Make sure that the timer is active:

```sh
systemctl --user status hex-descriptor-leakage-bandaid.timer
systemctl --user list-timers hex-descriptor-leakage-bandaid.timer
```

## Use the helper manually

Use this command:

```sh
bash /home/mobe/bin/hex-descriptor-leakage-bandaid/hex-descriptor-leakage-bandaid.sh
```

If the number of leaked descriptors is less than 700, the script exits with no output. If the number is 700 or more, the script writes a message and restarts `hex.service`.

## Read the log

Use this command to examine the last 20 entries:

```sh
journalctl --user -u hex-descriptor-leakage-bandaid.service -n 20
```

## Change the threshold

Open `/home/mobe/bin/hex-descriptor-leakage-bandaid/hex-descriptor-leakage-bandaid.sh` in a text editor. Change this line:

```
threshold=700
```

The threshold must stay less than 1024. The running Hex service has a soft file descriptor limit of 1024. A higher threshold can make Hex fail before the restart.

## Measure the current number of leaked descriptors

Use this command:

```sh
pid=$(pgrep -x hex | head -1); ls -l "/proc/$pid/fd" 2>/dev/null | grep -c '/dev/shm/.*deleted'
```

## Stop or disable the helper

Use this command to stop the timer and disable it at boot:

```sh
systemctl --user disable --now hex-descriptor-leakage-bandaid.timer
```

Remove the installed files if you do not want the helper.

## Limits

The helper does not examine the state of Hex. A restart closes the Hex window. A restart does not change the Hex configuration or saved history. If you usually dictate at 00:00, change the start time in the timer file or stop the timer at that time.

## Safety

Do not close the leaked descriptors from outside the Hex process. That action needs additional permissions and can crash the process. Use the service restart for cleanup.

## How I found the leak

I used these steps to find the leak and its cause.

1. Examine the Hex log file and the user journal:

   ```sh
   tail -n 100 /home/mobe/.local/share/hex/logs/process.log
   journalctl --user -u hex.service -n 100 --no-pager
   ```

   I found these errors:

   - `local API accept failed error=Too many open files (os error 24)`
   - `Could not create pipe` in `cpal-0.18.2/src/host/alsa/mod.rs:355`
   - `the display connection failed: Invalid argument (os error 22)`

   The error `Too many open files` shows a file descriptor problem.

2. Read the descriptor limit and measure the descriptors of the Hex process:

   ```sh
   pid=$(pgrep -x hex | head -1)
   grep 'Max open files' "/proc/$pid/limits"
   ls -l "/proc/$pid/fd" | grep -c '/dev/shm/.*deleted'
   ```

   At the time of diagnosis, PID 220955 had this line:

   ```
   Max open files            1024                 524288               files
   ```

   The soft limit was 1024. The process had 942 deleted `/dev/shm` descriptors.

3. Read the descriptor targets with `sudo`:

   ```sh
   sudo ls -l "/proc/$pid/fd" | grep '/dev/shm/.*deleted' | tail -n 10
   ```

   I read the target files with `sudo`. The contents and sizes identify these XKB keymaps:

   - fd 1000: `wtype` minimal keymap, `K1` to `Escape`, 1540 B.
   - fd 1001: `pc_us_inet(evdev)`, 35758 B.
   - fd 1002: `pc_us_inet(evdev)_altwin(swap_lalt_lwin)`, 35825 B.

4. Restart `hex.service` and measure the descriptors again:

   ```sh
   systemctl --user restart hex.service
   pid=$(pgrep -x hex | head -1)
   ls -l "/proc/$pid/fd" | grep -c '/dev/shm/.*deleted'
   ls "/proc/$pid/fd" | wc -l
   ```

   The deleted descriptor count changed from 942 to 0. The new Hex process had 69 to 91 descriptors in total.

5. Do a test of the visible window. I switched between the RT80 and the Apple keyboard with the Hex window open. The total descriptor count stayed at 91. The deleted descriptor count stayed at 0.

6. Cause the leak again without the Hex window. I measured the deleted descriptors, used `wtype -k F24`, and measured them again:

   ```sh
   pid=$(pgrep -x hex | head -1)
   ls -l "/proc/$pid/fd" | grep -c '/dev/shm/.*deleted'
   wtype -k F24
   ls -l "/proc/$pid/fd" | grep -c '/dev/shm/.*deleted'
   ```

   `wtype` sent 4 keymap updates with sizes 35758, 1540, 35758, and 35825 bytes. The deleted descriptor count increased by 4. The Hex log showed `window.open=false` during this test.

   This result shows the leak is in the background Rune Wayland client. The visible window code path does not cause it.

Each keymap update leaks one descriptor. The tests show that the leak is independent of the visible window.
