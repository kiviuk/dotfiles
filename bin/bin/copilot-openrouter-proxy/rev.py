### 1. Create the proxy user and folders

# sudo useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/bin/nologin openrouter-proxy
# sudo install -d -m 755 -o root -g root /opt/openrouter-proxy
# sudo install -d -m 750 -o root -g openrouter-proxy /etc/openrouter-proxy

### 2. Save the proxy script
import http.client
import http.server
import os
import sys
import urllib.parse

UPSTREAM = "openrouter.ai"
KEY_PATH = os.environ["OPENROUTER_KEY_FILE"]
LISTEN_ADDR = os.environ.get("LISTEN_ADDR", "127.0.0.1")
LISTEN_PORT = int(os.environ.get("LISTEN_PORT", "8787"))

with open(KEY_PATH, "r", encoding="utf-8") as f:
   API_KEY = f.read().strip()
if not API_KEY:
   raise SystemExit("empty OpenRouter key")

HOP = {
   "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
   "te", "trailer", "trailers", "transfer-encoding", "upgrade",
   "host", "content-length", "accept-encoding", "authorization",
}
RESPONSE_SKIP = {
   "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
   "te", "trailer", "trailers", "transfer-encoding", "upgrade",
   "content-length",
}

class Proxy(http.server.BaseHTTPRequestHandler):
   protocol_version = "HTTP/1.1"
   server_version = "openrouter-proxy"

   def log_message(self, fmt, *args):
       sys.stderr.write("%s %s\n" % (self.command, self.path.split("?", 1)[0]))

   def read_body(self):
       te = self.headers.get("Transfer-Encoding", "").lower()
       if "chunked" in te:
           parts = []
           while True:
               line = self.rfile.readline()
               if not line:
                   break
               size = int(line.split(b";", 1)[0].strip() or b"0", 16)
               if size == 0:
                   while self.rfile.readline() not in (b"\r\n", b"\n", b""):
                       pass
                   break
               parts.append(self.rfile.read(size))
               self.rfile.read(2)
           return b"".join(parts)
       length = self.headers.get("Content-Length")
       return self.rfile.read(int(length)) if length else b""

   def send_json_error(self, code, message):
       payload = ('{"error":{"message":"%s"}}' % message).encode()
       self.send_response(code)
       self.send_header("Content-Type", "application/json")
       self.send_header("Content-Length", str(len(payload)))
       self.end_headers()
       self.wfile.write(payload)

   def forward(self):
       url = urllib.parse.urlsplit(self.path)
       if url.path != "/api/v1" and not url.path.startswith("/api/v1/"):
           self.send_json_error(404, "path not allowed")
           return

       body = self.read_body() if self.command in ("POST", "PUT", "PATCH", "DELETE") else None
       headers = {name: value for name, value in self.headers.items() if name.lower() not in HOP}
       headers["Host"] = UPSTREAM
       headers["Authorization"] = "Bearer " + API_KEY

       target = url.path + ("?" + url.query if url.query else "")
       upstream = http.client.HTTPSConnection(UPSTREAM, timeout=300)
       try:
           upstream.request(self.command, target, body=body, headers=headers)
           resp = upstream.getresponse()
       except Exception as exc:
           upstream.close()
           sys.stderr.write("upstream error: %r\n" % (exc,))
           self.send_json_error(502, "upstream error")
           return

       try:
           no_body = self.command == "HEAD" or resp.status in (204, 304)
           self.send_response_only(resp.status, resp.reason)
           for name, value in resp.getheaders():
               if name.lower() not in RESPONSE_SKIP:
                   self.send_header(name, value)
           if not no_body:
               self.send_header("Transfer-Encoding", "chunked")
           self.end_headers()
           if not no_body:
               while True:
                   chunk = resp.read1(65536)
                   if not chunk:
                       break
                   self.wfile.write(b"%X\r\n" % len(chunk) + chunk + b"\r\n")
                   self.wfile.flush()
               self.wfile.write(b"0\r\n\r\n")
               self.wfile.flush()
       except (BrokenPipeError, ConnectionResetError):
           pass
       finally:
           upstream.close()

   do_GET = forward
   do_POST = forward
   do_OPTIONS = forward
   do_HEAD = forward
   do_PUT = forward
   do_PATCH = forward
   do_DELETE = forward

class Server(http.server.ThreadingHTTPServer):
   allow_reuse_address = True

if __name__ == "__main__":
   Server((LISTEN_ADDR, LISTEN_PORT), Proxy).serve_forever()


### 3. Store the real key

# This command reads the key without echo and does not put it into shell history.

# ```bash
# sudo bash -c 'read -r -s -p "OpenRouter key: " k; echo; \
#  printf "%s\n" "$k" > /etc/openrouter-proxy/key; \
#  chown root:openrouter-proxy /etc/openrouter-proxy/key; \
#  chmod 640 /etc/openrouter-proxy/key'
# ```   

 ### 4. Create and start the systemd service

#
#   sudo tee /etc/systemd/system/openrouter-proxy.service >/dev/null <<'UNIT'
#   [Unit]
#   Description=OpenRouter localhost key-injecting proxy
#   After=network-online.target
#   Wants=network-online.target

#   [Service]
#   Type=simple
#   User=openrouter-proxy
#   Group=openrouter-proxy
#   Environment=OPENROUTER_KEY_FILE=/etc/openrouter-proxy/key
#   Environment=LISTEN_ADDR=127.0.0.1
#   Environment=LISTEN_PORT=8787
#   ExecStart=/usr/bin/python3 /opt/openrouter-proxy/proxy.py
#   Restart=on-failure
#   RestartSec=2
#   NoNewPrivileges=yes
#   ProtectSystem=strict
#   ProtectHome=yes
#   PrivateTmp=yes
#   PrivateDevices=yes
#   ProtectKernelTunables=yes
#   ProtectKernelModules=yes
#   ProtectControlGroups=yes
#   RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX

#   [Install]
#   WantedBy=multi-user.target
#UNIT

#   sudo systemctl daemon-reload
#   sudo systemctl enable --now openrouter-proxy.service


### 5. Check the proxy

# systemctl status openrouter-proxy.service --no-pager
# curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8787/api/v1/models
# ls -l /etc/openrouter-proxy/key

# The key file must show root openrouter-proxy and mode 640.

### 6. Create user B and point Pi at the proxy

# sudo useradd -m -s /bin/bash piagent
# sudo -u piagent -H install -d -m 700 /home/piagent/.pi/agent

# Install Pi in a path that user B can execute, for example /usr/local/bin/pi. The copy under /home/mobe is not accessible to user B because /home/mobe is mode 700.

# Create /home/piagent/.pi/agent/models.json:

# ```json
#   {
#     "providers": {
#       "openrouter": {
#         "baseUrl": "http://127.0.0.1:8787/api/v1",
#         "modelOverrides": {
#           "deepseek/deepseek-v4.1-flash-1214": {
#             "maxTokens": 128000,
#             "compat": {
#               "openRouterRouting": {
#                 "only": ["fireworks/spot/flex", "pareto-inference/fp8"],
#                 "sort": "price",
#                 "allow_fallbacks": true
#               }
#             }
#           }
#         }
#       }
#     }
#   }
# ```

# Shorter:
# {
#   "providers": {
#     "openrouter": {
#       "baseUrl": "http://127.0.0.1:8787/api/v1"
#     }
#   }
# }
#

# Start Pi as user B with a dummy key:

# sudo -u piagent -H pi \
#   --model openrouter/deepseek/deepseek-v4.1-flash-1214 \
#   --api-key local-dummy

### 7. Verify the boundary

# sudo -u piagent cat /etc/openrouter-proxy/key
# sudo -u piagent cat /proc/$(systemctl show -p MainPID --value openrouter-proxy.service)/cmdline
# sudo -u piagent cat /proc/$(systemctl show -p MainPID --value openrouter-proxy.service)/environ

# Each command must fail with permission denied or show no key. The proxy command line holds only the script path.
# The proxy environment holds only file paths and ports.


# Share workspace 
# A shared `pi` group is a great way for both `mobe` and `piagent` to collaborate on the same project folder—**as long as you put that folder outside `/home/mobe`**.

# ### Why it must live outside `/home/mobe`
# Because `/home/mobe` is mode `700`, `piagent` still can't enter `/home/mobe/Projects/...` even if the inner folder belongs to group `pi`. (And you shouldn't loosen permissions on `/home/mobe` itself, or `piagent` could browse your other personal folders/dotfiles.)

# Instead, create the shared workspace under `/srv` (for example `/srv/piagent`):

# ```bash
# # 1. Create the shared group and add both users (NOT openrouter-proxy!)
# sudo groupadd pi
# sudo usermod -aG pi mobe
# sudo usermod -aG pi piagent

# # 2. Create the shared folder with setgid (2770) so new files inherit group "pi"
# sudo install -d -m 2770 -o mobe -g pi /srv/piagent
# ```

# *(Optional, recommended if `setfacl` is installed)*: Default `umask` (`022`) creates new files without group write permission,
# meaning `mobe` might not be able to edit files `piagent` creates (and vice versa). Default ACLs fix that automatically:

# ```bash
# sudo setfacl -R -d -m g:pi:rwX /srv/piagent
# sudo setfacl -R -m g:pi:rwX /srv/piagent
# ```

# Then log out and back in as `mobe` (or run `newgrp pi` in your current terminal) so your own shell picks up the new `pi` group, and launch `pi` in that directory:

# ```bash
# cd /srv/piagent
# sudo -u piagent -H pi --api-key local-dummy
# ```

# ### Two quick security reminders
# 1. **Keep the groups strictly separate:** `openrouter-proxy` must **never** be in `pi`, and `piagent` must **never** be in `openrouter-proxy`.
# 2. **Treat `/srv/piagent` as untrusted workspace:** Since `piagent` (and the model) can write files there,
#    check files like `.git/hooks/`, `Makefile`, or `package.json` scripts before running build/git commands on them as `mobe`.


# Bind mount (keeps the real folder in /home/mobe)
# If you don't want to move the folder out of /home/mobe at all, a Linux bind mount exposes
# only that single folder at /srv/piagent/myproj without letting piagent enter /home/mobe:

# Bash
# sudo install -d -m 770 -o mobe -g pi /srv/piagent/myproj
# sudo mount --bind /home/mobe/Projects/myproj /srv/piagent/myproj

# # Give group "pi" access to the files inside
# sudo setfacl -R -m g:pi:rwX /home/mobe/Projects/myproj
# sudo setfacl -R -d -m g:pi:rwX /home/mobe/Projects/myproj


# pi-bolt installation note:
# `pi-bolt` expects its binary (`pi`) to live inside that whole `pi-bolt-linux-x64-jit/` folder alongside `theme/`
# (just like your `~/.local/bin/pi-bolt` symlink does). When only the `pi` file was copied into `/usr/bin/`, `theme/` was left behind.

### Clean fix

# 1. **First check what you put in `/usr/bin/` (so you remove the stray copy cleanly):**
#    ```bash
#    ls -la /usr/bin/pi /usr/bin/pi-bolt 2>/dev/null
#    ls -la ~/.pi-bolt/pi-bolt-linux-x64-jit/
#    ```

# 2. **Copy the entire `pi-bolt-linux-x64-jit` folder to `/opt/pi-bolt` (owned by `root`, readable by everyone, writable by nobody else):**
#    ```bash
#    sudo rm -rf /opt/pi-bolt
#    sudo cp -a ~/.pi-bolt/pi-bolt-linux-x64-jit /opt/pi-bolt
#    sudo chown -R root:root /opt/pi-bolt
#    sudo chmod -R u=rwX,go=rX /opt/pi-bolt
#    ```

# 3. **Symlink `/usr/local/bin/pi` to `/opt/pi-bolt/pi` (matching how `~/.local/bin/pi-bolt` works) and remove the stray `/usr/bin/` copy:**
#    ```bash
#    sudo ln -sfn /opt/pi-bolt/pi /usr/local/bin/pi
#    sudo ln -sfn /opt/pi-bolt/pi /usr/local/bin/pi-bolt
#    sudo rm -f /usr/bin/pi /usr/bin/pi-bolt   # only delete whichever stray copy you created
#    ```

# 4. **Verify `piagent` finds it and test `/settings`:**
#    ```bash
#    sudo -u piagent -H which pi
#    cd /srv/piagent/empty
#    sudo -u piagent -H pi -r --api-key local-dummy
#    ```

# *(One small note: if you run `pi-bolt`'s self-updater as `mobe` later, it will update `~/.pi-bolt/`
# rather than `/opt/pi-bolt/`, so just re-run step 2 whenever you want `piagent` on the newer version.)*


# Install pi baseline files for user piagent.
# for item in settings.json keybindings.json AGENTS.md themes prompts skills extensions; do
#   if [ -e ~/.pi/agent/"$item" ]; then
#     sudo cp -a ~/.pi/agent/"$item" /home/piagent/.pi/agent/
#   fi
# done
# sudo chown -R piagent:piagent /home/piagent/.pi

# Quick sanity check that no real key slipped over:
# sudo ls -la /home/piagent/.pi/agent/
# sudo grep -rn "sk-or-" /home/piagent/.pi/agent/ 2>/dev/null || echo "Clean"


# Start Pi as user piagent with a dummy key and the proxy:
# sudo -u piagent -H bash -c 'cd ~ && exec pi --api-key local-dummy --model openrouter/deepseek/deepseek-v4.1-flash-1214'
