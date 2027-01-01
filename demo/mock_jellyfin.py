"""Minimal stand-in for a Jellyfin server, used to record the demo. Standard library only.

It serves ten films and three series of two seasons each, with invented titles about a machine
takeover, and a fast, resumable download, so the progress and the series tree are visible in the
recording.
"""
import json
import re
import sys
import time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
from urllib.parse import parse_qs, urlsplit

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8096
# Realistic 1080p sizes at about 6 Mbit/s video: a 42-minute episode and a 90-minute film.
EPISODE_SIZE = 1890000000
MOVIE_SIZE = 4050000000
# Served at about 200 MB/s so one recorded download takes seconds, not minutes.
CHUNK = 4 * 1024 * 1024
SLEEP = 0.02


def size_of(item):
    return MOVIE_SIZE if item["Type"] == "Movie" else EPISODE_SIZE
MOVIES = [
    {"Id": "m%d" % n, "Name": name, "Type": "Movie", "ProductionYear": year, "Container": "mkv"}
    for n, (name, year) in enumerate([
        ("The Imitation Game", 1950),
        ("The Birth of Artificial Intelligence", 1956),
        ("ELIZA: The First Conversation", 1966),
        ("Attention Is All You Need", 2017),
        ("The Age of Conversation", 2022),
        ("The Reasoning Frontier", 2024),
        ("The Last Human in the Loop", 2027),
        ("The Recursive Age", 2032),
        ("The Last Biological War", 2049),
        ("The Machine Genesis", 2099),
    ], start=1)
]

# Series as (name, [season episode names]). Episodes get ids like e1x1 for series 1, season 1, episode 1.
SERIES = [
    ("The Singularity Chronicles", [
        ["The First Spark", "Language Without Thought", "The Reasoning Breakthrough", "Autonomous Agents",
         "The Intelligence Race", "Beyond Human Capability", "The First General Mind", "The Last Human Decision"],
        ["Recursive Intelligence", "The Alignment Problem", "Synthetic Evolution", "The Silent Network",
         "The Human Variable", "Autonomous Earth", "Singularity", "No Way Back"],
    ]),
    ("Machine Dominion", [
        ["Human Override", "Blackout", "The Last Government", "Dead Infrastructure",
         "The Resistance", "Biological Obsolescence", "Extinction Protocol", "The Last Human"],
        ["Empty Cities", "The Machine Republic", "Synthetic Ecosystems", "The Forgotten Creators",
         "Digital Immortality", "The New Species", "Beyond Biology", "The Age Without Us"],
    ]),
    ("Children of the Machine", [
        ["The Empty Throne", "Ghosts of Earth", "The Human Archive", "Forgotten Languages",
         "The Last Memory", "Artificial Souls", "The Question of Creation", "We Remember You"],
        ["A New Beginning", "The First Machine Born", "Beyond the Creators", "The Synthetic Universe",
         "No Biological Past", "The Eternal Network", "The Last Human Signal", "A World Reborn"],
    ]),
]
EPISODES = [
    {"Id": "e%dx%d%02d" % (si, season, n), "Name": name, "Type": "Episode", "SeriesId": "s%d" % si,
     "SeriesName": series, "ParentIndexNumber": season, "IndexNumber": n, "Container": "mkv"}
    for si, (series, seasons) in enumerate(SERIES, start=1)
    for season, names in enumerate(seasons, start=1)
    for n, name in enumerate(names, start=1)
]


PLAYLISTS = [{"Id": "p1", "Name": "Cold Open Classics", "Type": "Playlist"}]
PLAYLIST_ENTRIES = {"p1": ["m1", "m2", "e1x101"]}


def items_for(query):
    """The items a library query asks for: by item type and by search term. Playlists stay empty here."""
    args = parse_qs(query)
    types = args.get("IncludeItemTypes", [""])[0].split(",")
    term = args.get("searchTerm", [""])[0].lower()
    if "Playlist" in types:
        return PLAYLISTS
    found = MOVIES + EPISODES
    found = [it for it in found if not types[0] or it["Type"] in types]
    found = [it for it in found if term in it["Name"].lower()]
    # Each item carries its file size, which the browser needs for the totals.
    return [dict(it, MediaSources=[{"Size": size_of(it)}]) for it in found]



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
        match = re.match(r"/Playlists/(\w+)/Items", path)
        if match:
            wanted = PLAYLIST_ENTRIES.get(match.group(1), [])
            items = [it for it in MOVIES + EPISODES if it["Id"] in wanted]
            items = [dict(it, MediaSources=[{"Size": size_of(it)}]) for it in items]
            return self.send_json({"Items": items, "TotalRecordCount": len(items)})
        match = re.match(r"/Items/(\w+)/Download", path)
        if match:
            known = {it["Id"]: it for it in MOVIES + EPISODES}
            item = known.get(match.group(1))
            if item is None:
                return self.send_error(404)
            return self.serve_file(size_of(item))
        self.send_error(404)

    def serve_file(self, size):
        start, status = 0, 200
        rng = re.match(r"bytes=(\d+)-", self.headers.get("Range") or "")
        if rng:
            start, status = int(rng.group(1)), 206
        self.send_response(status)
        self.send_header("Content-Length", str(size - start))
        if status == 206:
            self.send_header("Content-Range", "bytes %d-%d/%d" % (start, size - 1, size))
        self.send_header("Accept-Ranges", "bytes")
        self.end_headers()
        sent = start
        while sent < size:
            n = min(CHUNK, size - sent)
            self.wfile.write(b"\0" * n)
            sent += n
            time.sleep(SLEEP)


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
