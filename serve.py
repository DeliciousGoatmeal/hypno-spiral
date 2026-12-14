#!/usr/bin/env python3
"""Serve the Hypno Spiral app to a Meta Quest on your local network.

WebXR only works in a "secure context", so the Quest needs an https:// address. This
script makes a self-signed certificate (using OpenSSL, which ships with Git for Windows),
serves ./www over HTTPS and prints the address to open in Meta Quest Browser.

    python serve.py              # https://<your-pc-ip>:8443/
    python serve.py --port 9000
    python serve.py --http       # plain http on localhost only (e.g. for `adb reverse`)

The first time you open it, Quest Browser warns about the certificate: choose
Advanced -> Proceed. (Self-signed certificates can't install the offline PWA; host the
www/ folder on any HTTPS static host for that, see README.md.)
"""
import argparse
import functools
import http.server
import shutil
import socket
import ssl
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
WWW = ROOT / "www"
CERT_DIR = ROOT / ".certs"          # kept outside www/ so the private key is never served


def lan_ips():
    """Likely addresses of this PC on the local network, best guess first."""
    ips = []
    try:                            # picks the outbound interface; sends no packets
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("10.255.255.255", 1))
            ips.append(s.getsockname()[0])
    except OSError:
        pass
    try:
        for ip in socket.gethostbyname_ex(socket.gethostname())[2]:
            if not ip.startswith("127.") and ip not in ips:
                ips.append(ip)
    except OSError:
        pass
    return ips


def find_openssl():
    found = shutil.which("openssl")
    if found:
        return found
    for p in (r"C:\Program Files\Git\usr\bin\openssl.exe",
              r"C:\Program Files\Git\mingw64\bin\openssl.exe",
              r"C:\Program Files (x86)\Git\usr\bin\openssl.exe"):
        if Path(p).exists():
            return p
    return None


def ensure_cert(ips):
    cert, key, sans = CERT_DIR / "cert.pem", CERT_DIR / "key.pem", CERT_DIR / "cert.sans"
    wanted = "DNS:localhost,IP:127.0.0.1" + "".join(f",IP:{ip}" for ip in ips)
    if cert.exists() and key.exists() and sans.exists() and sans.read_text() == wanted:
        return cert, key
    openssl = find_openssl()
    if not openssl:
        sys.exit("OpenSSL not found. Install Git for Windows (it bundles OpenSSL) or run with --http.")
    CERT_DIR.mkdir(exist_ok=True)
    print("Creating a self-signed certificate for:", wanted.replace("IP:", "").replace("DNS:", ""))
    r = subprocess.run(
        [openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "825",
         "-keyout", str(key), "-out", str(cert), "-subj", "/CN=hypno-spiral-quest",
         "-addext", f"subjectAltName={wanted}"],
        capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit("OpenSSL failed:\n" + r.stderr)
    sans.write_text(wanted)
    return cert, key


class Handler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map,
                      ".webmanifest": "application/manifest+json", ".js": "text/javascript",
                      ".ttf": "font/ttf"}

    def end_headers(self):
        self.send_header("Cache-Control", "no-cache")
        super().end_headers()

    def log_message(self, fmt, *args):      # quiet, except for errors
        if args and str(args[1]).startswith(("4", "5")):
            super().log_message(fmt, *args)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", type=int, default=8443)
    ap.add_argument("--http", action="store_true", help="plain HTTP on localhost only (no certificate)")
    args = ap.parse_args()
    sys.stdout.reconfigure(line_buffering=True)

    handler = functools.partial(Handler, directory=str(WWW))
    if args.http:
        server = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), handler)
        urls = [f"http://localhost:{args.port}/"]
    else:
        ips = lan_ips()
        cert, key = ensure_cert(ips)
        server = http.server.ThreadingHTTPServer(("0.0.0.0", args.port), handler)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(cert, key)
        server.socket = ctx.wrap_socket(server.socket, server_side=True)
        urls = [f"https://{ip}:{args.port}/" for ip in ips] or [f"https://localhost:{args.port}/"]

    print("\nHypno Spiral is being served. On the Quest, open Meta Quest Browser and go to:\n")
    for u in urls:
        print("    ", u)
    print("\n(Quest and PC must be on the same Wi-Fi. Windows may ask to allow Python through the firewall: allow on Private networks.)")
    print("Press Ctrl+C to stop.\n")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")


if __name__ == "__main__":
    main()
