# copilot-proxy

Local OpenAI-compatible bridge for GitHub Copilot on `127.0.0.1:8788`.

The bridge keeps the long-lived GitHub OAuth token in `/etc/copilot-proxy/token`.
It exchanges that token for a short-lived Copilot JWT, adds the Copilot client
headers, and forwards `/v1/*` requests to the Copilot API host. Clients use a
dummy API key and never see the GitHub token.

## Files

- `proxy.py`: the bridge. It needs only the Python standard library.
- `copilot-proxy.service`: the systemd unit. It mirrors `openrouter-proxy.service`.
- `models.json.example`: a `models.json` for piagent with the `copilot-local` provider.

## Install as root

1. Create the service user and install the files:

   ```sh
   useradd --system --no-create-home --shell /usr/sbin/nologin copilot-proxy
   install -d -o root -g root -m 0755 /opt/copilot-proxy
   install -d -o root -g copilot-proxy -m 0750 /etc/copilot-proxy
   install -o root -g root -m 0644 proxy.py /opt/copilot-proxy/proxy.py
   install -o root -g root -m 0644 copilot-proxy.service /etc/systemd/system/copilot-proxy.service
   ```

2. Copy the GitHub OAuth token from mobe's pi login into the token file:

   ```sh
   ( umask 077; jq -r '.["github-copilot"].refresh' /home/mobe/.pi/agent/auth.json > /etc/copilot-proxy/token )
   chown root:copilot-proxy /etc/copilot-proxy/token
   chmod 0640 /etc/copilot-proxy/token
   ```

   For a GitHub Enterprise account, also add
   `Environment=COPILOT_ENTERPRISE_DOMAIN=company.ghe.com` to the unit.

3. Start the service:

   ```sh
   systemctl daemon-reload
   systemctl enable --now copilot-proxy
   ```

4. Check the bridge:

   ```sh
   systemctl status copilot-proxy --no-pager
   curl -s http://127.0.0.1:8788/v1/models -H "Authorization: Bearer local-dummy" | head -c 300
   ```

5. Install the piagent configuration, then select a model with `/model`:

   ```sh
   install -o piagent -g piagent -m 0644 models.json.example /home/piagent/.pi/agent/models.json
   ```

   In `/home/piagent/.pi/agent/settings.json`, replace the `github-copilot/*`
   entries in `enabledModels` with the matching `copilot-local/*` IDs.

## Options

- `COPILOT_TOKEN_FILE`: path to the GitHub OAuth token file. Default
  `/etc/copilot-proxy/token`.
- `COPILOT_ENTERPRISE_DOMAIN`: GitHub Enterprise domain. Optional.
- `COPILOT_PROXY_KEY_FILE`: path to a local key file. When set, clients must
  send `Authorization: Bearer <key>`. Optional.
- `LISTEN_ADDR`, `LISTEN_PORT`: listen address. Default `127.0.0.1:8788`.

## Path and header behavior

- The bridge accepts only paths that start with `/v1`. It removes one `/v1`
  prefix, so `/v1/responses` goes to `/responses` and `/v1/v1/messages` goes to
  `/v1/messages`.
- It sets `Authorization` to the Copilot JWT. It sets `User-Agent`,
  `Editor-Version`, `Editor-Plugin-Version`, `Copilot-Integration-Id`,
  `Openai-Intent`, and `X-GitHub-Api-Version`.
- It sets `X-Initiator: user` when the last message is from the user, and
  `X-Initiator: agent` for all other last messages.
- It sets `Copilot-Vision-Request: true` when the request has an image part.
- On an upstream `401`, it exchanges the token again and retries one time.
