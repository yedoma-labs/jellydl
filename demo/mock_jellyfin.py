"""Minimal stand-in for a Jellyfin server, used to record the demo. Standard library only.

It serves three movies, one series with three episodes and a slow, resumable download, so the
progress and the series tree are visible in the recording.
"""
import json
import re
import sys
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import parse_qs, urlsplit

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8096
SIZE = 12 * 1024 * 1024
CHUNK = 64 * 1024
MOVIES = [
    {"Id": "m1", "Name": "Nimbus Quarry", "Type": "Movie", "ProductionYear": 2021, "Container": "mkv"},
    {"Id": "m2", "Name": "Velvet Meridian", "Type": "Movie", "ProductionYear": 2016, "Container": "mkv"},
    {"Id": "m3", "Name": "Lantern Field", "Type": "Movie", "ProductionYear": 2017, "Container": "mkv"},
]
EPISODES = [
    {"Id": "e%d" % n, "Name": name, "Type": "Episode", "SeriesId": "s1", "SeriesName": "Harbor Lights",
     "ParentIndexNumber": 1, "IndexNumber": n, "Container": "mkv"}
    for n, name in [(1, "Pilot"), (2, "Low Tide"), (3, "The Lantern")]
]


def items_for(query):
    """The items a library query asks for: by item type and by search term. Playlists stay empty here."""
    args = parse_qs(query)
    types = args.get("IncludeItemTypes", [""])[0].split(",")
    term = args.get("searchTerm", [""])[0].lower()
    if "Playlist" in types:
        return []
    found = MOVIES + EPISODES
    found = [it for it in found if not types[0] or it["Type"] in types]
    found = [it for it in found if term in it["Name"].lower()]
    # Each item carries its file size, which the browser needs for the totals.
    return [dict(it, MediaSources=[{"Size": SIZE}]) for it in found]



class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send_json(self, obj):
        body = json.dumps(obj).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.path.startswith("/Users/AuthenticateByName"):
            self.rfile.read(int(self.headers.get("Content-Length", 0)))
            return self.send_json({"AccessToken": "demo-token", "User": {"Id": "u1"}})
        self.send_error(404)

    def do_GET(self):
        path = self.path
        if path.startswith("/Users/u1/Views"):
            return self.send_json({"Items": [{"Id": "lib1", "Name": "Movies", "CollectionType": "movies", "Type": "CollectionFolder"}], "TotalRecordCount": 1})
        if path.startswith("/Items?"):
            items = items_for(urlsplit(path).query)
            return self.send_json({"Items": items, "TotalRecordCount": len(items)})
        match = re.match(r"/Items/(\w+)/Download", path)
        if match:
            return self.serve_file()
        self.send_error(404)

    def serve_file(self):
        start, status = 0, 200
        rng = re.match(r"bytes=(\d+)-", self.headers.get("Range") or "")
        if rng:
            start, status = int(rng.group(1)), 206
        self.send_response(status)
        self.send_header("Content-Length", str(SIZE - start))
        if status == 206:
            self.send_header("Content-Range", "bytes %d-%d/%d" % (start, SIZE - 1, SIZE))
        self.send_header("Accept-Ranges", "bytes")
        self.end_headers()
        sent = start
        while sent < SIZE:
            n = min(CHUNK, SIZE - sent)
            self.wfile.write(b"\0" * n)
            sent += n
            time.sleep(0.03)


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
