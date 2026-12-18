# mac-cam

Turn a Mac that is always on into a camera you can open from your phone's
browser. No app on the phone.

- **On demand:** the camera runs only while someone is watching. It turns
  off about 10 seconds after the last viewer closes the page.
- **Visible:** while the camera is on, every screen of the Mac shows a red
  frame and a "CAMERA LIVE" banner above all other apps, with the number of
  people watching.
- **Password:** every viewer signs in with a user name and password.
- **Plays anywhere:** video is HLS, which iPhone Safari and Android Chrome
  play natively. Expect a delay of a few seconds. Audio is off.

```
camera -> ffmpeg -> MediaMTX :8888 -> same Wi-Fi:  http://<mac>.local:8888/cam/
          (on demand)   |
                        +-> tunnel -> your server or Cloudflare -> https://<host>/cam/
```

## Install

```bash
brew install mediamtx ffmpeg
```

```bash
bin/install.sh
```

This starts two login services: MediaMTX and the screen overlay. It prints
the address for the same Wi-Fi. The user name and password are created once
and kept in `config.env`, which is not in git.

The first time the camera opens, macOS may ask for camera access: click
Allow.

To pick another camera or size, see `config.env.example`. List camera names
with:

```bash
ffmpeg -f avfoundation -list_devices true -i ""
```

## Outside access

Pick one. In both, the password is still checked by MediaMTX on the Mac.

### A. A server you own (SSH reverse tunnel)

You need a server with a public HTTPS address and key-based SSH login from
the Mac.

1. On the Mac:

   ```bash
   bin/ssh-tunnel-setup.sh my-server
   ```

   `my-server` is a Host from `~/.ssh/config`. The Mac keeps an SSH
   connection open and the camera page appears on the server at
   `127.0.0.1:18888`, reachable only from the server itself.
2. On the server, forward `/cam/*` to that port. With Caddy:

   ```
   cam.example.com {
       handle /cam/* {
           reverse_proxy 127.0.0.1:18888
       }
   }
   ```
3. Open `https://cam.example.com/cam/` on the phone.

### B. Cloudflare Tunnel

You need a domain managed in Cloudflare.

```bash
brew install cloudflared
```

```bash
bin/tunnel-setup.sh cam.example.com
```

For a second lock, add a Cloudflare Access application for the hostname
(Zero Trust > Access > Applications) that allows only your email.

## Keeping it up

- The services are LaunchAgents: they start when the user logs in and
  restart if they stop. After a reboot someone has to log in once.
- The Mac must not sleep: System Settings > Battery > Options > "Prevent
  automatic sleeping on power adapter when the display is off".
- A MacBook with the lid closed sleeps unless it has power and an external
  display, and its built-in camera is off with the lid closed. Use a USB
  camera in that case.

## Files

| File | What it does |
| --- | --- |
| `mediamtx.yml` | MediaMTX settings, without the password |
| `bin/capture.sh` | ffmpeg command that reads the camera |
| `bin/install.sh` | builds the overlay, writes `run/mediamtx.yml` with the login, starts the services |
| `overlay/main.swift` | the on-screen "CAMERA LIVE" frame and banner |
| `bin/ssh-tunnel-setup.sh` | SSH reverse tunnel to your own server |
| `bin/tunnel-setup.sh` | Cloudflare Tunnel |
| `bin/uninstall.sh` | stops and removes all services |

Not in git: `config.env` (password), `run/`, `logs/`.

## Notes

- Change the password by editing `CAM_PASS` in `config.env` and running
  `bin/install.sh` again.
- Running `bin/capture.sh` by hand from some terminals or app sandboxes can
  hang on camera access. Test through the service and the page instead.
- If the camera sees other people, check the notice and consent rules that
  apply to you before using it.
