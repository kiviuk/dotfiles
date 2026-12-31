import hmac
import http.client
import http.server
import json
import os
import re
import sys
import threading
import time
import urllib.parse

TOKEN_FILE = os.environ.get("COPILOT_TOKEN_FILE") or "/etc/copilot-proxy/token"
ENTERPRISE_DOMAIN = os.environ.get("COPILOT_ENTERPRISE_DOMAIN", "").strip() or None
PROXY_KEY_FILE = os.environ.get("COPILOT_PROXY_KEY_FILE", "").strip()
LISTEN_ADDR = os.environ.get("LISTEN_ADDR", "127.0.0.1")
LISTEN_PORT = int(os.environ.get("LISTEN_PORT", "8788"))

COPILOT_HEADERS = {
   "User-Agent": "GitHubCopilotChat/0.35.0",
   "Editor-Version": "vscode/1.107.0",
   "Editor-Plugin-Version": "copilot-chat/0.35.0",
   "Copilot-Integration-Id": "vscode-chat",
}
COPILOT_API_VERSION = "2026-06-01"

HOP = {
   "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
   "te", "trailer", "trailers", "transfer-encoding", "upgrade",
   "host", "content-length", "accept-encoding", "authorization",
}
REQUEST_SKIP = HOP | {
   "user-agent", "editor-version", "editor-plugin-version",
   "copilot-integration-id", "x-initiator", "openai-intent",
   "x-github-api-version", "copilot-vision-request",
}
RESPONSE_SKIP = {
   "connection", "keep-alive", "proxy-authenticate", "proxy-authorization",
   "te", "trailer", "trailers", "transfer-encoding", "upgrade",
   "content-length",
}

TOKEN_LOCK = threading.Lock()
TOKEN_STATE = {"access": None, "base": None, "expires": 0.0}


def read_secret(path, label):
   with open(path, "r", encoding="utf-8") as f:
       value = f.read().strip()
   if not value:
       raise SystemExit("empty %s" % label)
   return value


def domain():
   return ENTERPRISE_DOMAIN or "github.com"


def base_url_from_token(token):
   match = re.search(r"proxy-ep=([^;]+)", token)
   if match:
       api_host = re.sub(r"^proxy\.", "api.", match.group(1).strip())
       return "https://" + api_host
   if ENTERPRISE_DOMAIN:
       return "https://copilot-api." + ENTERPRISE_DOMAIN
   return "https://api.individual.githubcopilot.com"


def exchange_token():
   host = "api." + domain()
   headers = dict(COPILOT_HEADERS)
   headers["Accept"] = "application/json"
   headers["Authorization"] = "Bearer " + read_secret(TOKEN_FILE, "Copilot token")
   conn = http.client.HTTPSConnection(host, timeout=30)
   try:
       conn.request("GET", "/copilot_internal/v2/token", headers=headers)
       resp = conn.getresponse()
       raw = resp.read()
   finally:
       conn.close()
   if resp.status != 200:
       raise RuntimeError("token exchange failed: %d %s" % (resp.status, raw[:200]))
   data = json.loads(raw)
   access = data["token"]
   expires_at = float(data["expires_at"])
   if not isinstance(access, str) or not access:
       raise RuntimeError("token exchange returned no token")
   return access, expires_at


def get_copilot_token(force=False):
   with TOKEN_LOCK:
       now = time.time()
       if (not force and TOKEN_STATE["access"]
               and TOKEN_STATE["expires"] - 300 > now):
           return TOKEN_STATE["access"], TOKEN_STATE["base"]
       access, expires_at = exchange_token()
       TOKEN_STATE["access"] = access
       TOKEN_STATE["base"] = base_url_from_token(access)
       TOKEN_STATE["expires"] = expires_at
       return TOKEN_STATE["access"], TOKEN_STATE["base"]


def infer_headers(body):
   initiator = "user"
   vision = False
   if not body:
       return initiator, vision
   try:
       data = json.loads(body)
   except (ValueError, UnicodeDecodeError):
       return initiator, vision
   if not isinstance(data, dict):
       return initiator, vision
   items = []
   if isinstance(data.get("messages"), list):
       items.extend(data["messages"])
   if isinstance(data.get("input"), list):
       items.extend(data["input"])
   if items and isinstance(items[-1], dict):
       last = items[-1]
       role = last.get("role")
       kind = last.get("type")
       if role is not None:
           initiator = "user" if role == "user" else "agent"
       elif kind in ("function_call", "function_call_output", "custom_tool_call",
                     "custom_tool_call_output", "reasoning"):
           initiator = "agent"
   for item in items:
       if not isinstance(item, dict):
           continue
       if item.get("type") == "input_image":
           vision = True
       content = item.get("content")
       if isinstance(content, list):
           for part in content:
               if isinstance(part, dict) and part.get("type") in ("image_url", "input_image", "image"):
                   vision = True
   return initiator, vision


class Proxy(http.server.BaseHTTPRequestHandler):
   protocol_version = "HTTP/1.1"
   server_version = "copilot-proxy"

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
       payload = json.dumps({"error": {"message": message}}).encode()
       self.send_response(code)
       self.send_header("Content-Type", "application/json")
       self.send_header("Content-Length", str(len(payload)))
       self.end_headers()
       self.wfile.write(payload)

   def client_authorized(self):
       if not PROXY_KEY:
           return True
       header = self.headers.get("Authorization", "")
       return hmac.compare_digest(header, "Bearer " + PROXY_KEY)

   def forward(self):
       if not self.client_authorized():
           self.send_json_error(401, "invalid local proxy key")
           return
       url = urllib.parse.urlsplit(self.path)
       path = url.path
       if path == "/v1" or path.startswith("/v1/"):
           target_path = path[3:] or "/"
       else:
           self.send_json_error(404, "path not allowed")
           return

       body = self.read_body() if self.command in ("POST", "PUT", "PATCH", "DELETE") else None
       headers = {name: value for name, value in self.headers.items()
                  if name.lower() not in REQUEST_SKIP}
       headers.update(COPILOT_HEADERS)
       initiator, vision = infer_headers(body)
       headers["X-Initiator"] = initiator
       headers["Openai-Intent"] = "conversation-edits"
       headers["X-GitHub-Api-Version"] = COPILOT_API_VERSION
       if vision:
           headers["Copilot-Vision-Request"] = "true"

       target = target_path + ("?" + url.query if url.query else "")
       upstream = None
       resp = None
       for attempt in (0, 1):
           try:
               jwt, base = get_copilot_token(force=attempt == 1)
           except Exception as exc:
               sys.stderr.write("token error: %r\n" % (exc,))
               self.send_json_error(502, "token exchange failed")
               return
           parsed = urllib.parse.urlsplit(base)
           request_headers = dict(headers)
           request_headers["Authorization"] = "Bearer " + jwt
           upstream = http.client.HTTPSConnection(parsed.hostname, parsed.port or 443, timeout=300)
           try:
               upstream.request(self.command, target, body=body, headers=request_headers)
               resp = upstream.getresponse()
           except Exception as exc:
               upstream.close()
               upstream = None
               sys.stderr.write("upstream error: %r\n" % (exc,))
               self.send_json_error(502, "upstream error")
               return
           if resp.status == 401 and attempt == 0:
               resp.read()
               upstream.close()
               upstream = None
               continue
           break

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


PROXY_KEY = read_secret(PROXY_KEY_FILE, "local proxy key") if PROXY_KEY_FILE else None

if __name__ == "__main__":
   read_secret(TOKEN_FILE, "Copilot token")
   Server((LISTEN_ADDR, LISTEN_PORT), Proxy).serve_forever()
