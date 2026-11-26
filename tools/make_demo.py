#!/usr/bin/env python3 -I
"""Builds the ElBee Player demo: playlist, TV guide, logos, posters, live channels, radio, films and series.
Everything is made up and drawn by tools/demo_art.swift; no stock footage, no real channels, brands or people.

    tools/make_demo.py [--base URL] [--only guide|art|live|radio|films|series ...] [--days N] [--jobs N]

Run from the repository root. Needs swiftc (Xcode's command-line tools) and ffmpeg with libx264.

  playlist.m3u     the LINEUP below (19 channels from 10 streams), 2 radio stations, FILMS and SERIES. Absolute addresses under
                   --base (default https://elbeehq.github.io/elbee-player-demo).
  guide.xml.gz     XMLTV for the 8 channels from 00:00 UTC two days ago for --days days (default 400). The guide is a
                   fixed file, so it runs out: remake it with `--only guide` well before the last day (the build prints
                   it), commit and push.
  img/             logo-<slug>.png (400x400 flat marks), poster-<n>.jpg (films), poster-<series>.jpg.
  hls/<slug>/      a 2-minute 720p25 loop cut in 6-second segments; index.m3u8 lists it 30 times (an hour, with
                   discontinuities), so it plays on like a channel without a server. Radio the same, audio only.
  hls/film-<n>.mp4 a 90-second 540p film. hls/series/<series>/sNNeNN.mp4 a 40-second 540p episode.

The addresses and channel ids are what store reviewers were given: keep them (hls/<slug>/index.m3u8, <slug>.demo,
img/logo-<slug>.png, img/poster-<n>.jpg, hls/film-<n>.mp4).
"""
import argparse, concurrent.futures as cf, datetime as dt, gzip, hashlib, os, random, shutil, subprocess, sys, tempfile
from xml.sax.saxutils import escape, quoteattr

ROOT = os.getcwd()
HERE = os.path.dirname(os.path.abspath(__file__))

# The pictures behind the channels: (slug, scene, seed, root Hz). hls/<slug>/index.m3u8. The first 8 are the addresses
# store reviewers were given; several channels below share a stream, as providers' backup and quality versions do.
STREAMS = [
    ("news1", "globe", 1, 196), ("news2", "ribbons", 1, 220), ("ch0001", "city", 1, 174), ("sports1", "pitch", 1, 247),
    ("sports2", "hills", 1, 165), ("ch0002", "sea", 1, 185), ("ch0003", "aurora", 1, 147), ("ch0004", "bokeh", 1, 208),
    ("ch0005", "city", 2, 233), ("ch0006", "hills", 0, 262),
]
# Logos: slug -> (mark, hue). img/logo-<slug>.png
LOGOS = {
    "news1": ("star", 0.58), "news2": ("waves", 0.63), "ch0001": ("river", 0.49), "sports1": ("ball", 0.99),
    "sports2": ("peaks", 0.36), "ch0002": ("bird", 0.07), "ch0003": ("leaf", 0.80), "ch0004": ("bells", 0.91),
    "lumiere": ("star", 0.12), "riviere": ("river", 0.55), "cote": ("bird", 0.52), "nordlicht": ("star", 0.75),
    "bergblick": ("peaks", 0.27), "faro": ("ball", 0.04), "polder": ("waves", 0.45), "lantern": ("leaf", 0.15),
    "driftwood-tv": ("bars", 0.88), "radio1": ("bars", 0.10), "radio2": ("moon", 0.70),
}
# The live line-up as the playlist lists it: (group, name, tvg-id, stream, logo, guide). Provider-style country prefixes
# ("UK| ", "FR| ") are what the apps read a category's country and language from; "FHD" and "[Backup]" are the tags
# Hide Provider Tags and Combine Channel Versions act on. A version shares its channel's tvg-id (and guide).
LINEUP = [
    ("UK| News", "Northlight News", "news1.demo", "news1", "news1", "news1"),
    ("UK| News", "Northlight News FHD", "news1.demo", "news1", "news1", None),
    ("UK| News", "Cobalt News 24", "news2.demo", "news2", "news2", "news2"),
    ("UK| News", "Riverside Local", "ch0001.demo", "ch0001", "ch0001", "ch0001"),
    ("UK| Sports", "Harbour Sport", "sports1.demo", "sports1", "sports1", "sports1"),
    ("UK| Sports", "Harbour Sport [Backup]", "sports1.demo", "sports1", "sports1", None),
    ("UK| Sports", "Ridgeline Sport", "sports2.demo", "sports2", "sports2", "sports2"),
    ("UK| Sports", "Kestrel Sport", "ch0002.demo", "ch0002", "ch0002", "ch0002"),
    ("UK| Entertainment", "Orchard TV", "ch0003.demo", "ch0003", "ch0003", "ch0003"),
    ("UK| Entertainment", "Foxglove Drama", "ch0004.demo", "ch0004", "ch0004", "ch0004"),
    ("FR| Actualités", "FR| Lumière Info", "lumiere.fr.demo", "ch0005", "lumiere", "fr-news"),
    ("FR| Actualités", "FR| Rivière 24", "riviere.fr.demo", "ch0001", "riviere", "fr-news"),
    ("FR| Sport", "FR| Côte Sport HD", "cote.fr.demo", "ch0002", "cote", "fr-sport"),
    ("DE| Nachrichten", "DE| Nordlicht Aktuell", "nordlicht.de.demo", "news1", "nordlicht", "de-news"),
    ("DE| Sport", "DE| Bergblick Sport", "bergblick.de.demo", "sports2", "bergblick", "de-sport"),
    ("ES| Deportes", "ES| Faro Deportes", "faro.es.demo", "sports1", "faro", "es-sport"),
    ("NL| Nieuws", "NL| Polder Nieuws", "polder.nl.demo", "news2", "polder", "nl-news"),
    ("Kids", "Little Lantern", "lantern.demo", "ch0006", "lantern", "kids"),
    ("Music", "Driftwood TV", "driftwood-tv.demo", "ch0004", "driftwood-tv", "music"),
]
RADIO = [  # (group, name, slug, root Hz)
    ("Radio", "Driftwood FM", "radio1", 220),
    ("Radio", "Nightjar Radio", "radio2", 196),
]
FILMS = [  # (group, title, n, scene, seed)
    ("UK| Drama", "The Night Ferry to Kell", 1, "sea", 2),
    ("UK| Drama", "Lanterns over Ostra", 2, "city", 2),
    ("UK| Drama", "Halden Vale", 3, "hills", 2),
    ("UK| Comedy", "Mabel's Second Helpings", 4, "bokeh", 0),
    ("UK| Comedy", "The Spare Key Club", 5, "city", 3),
    ("UK| Comedy", "Holiday at Pellow Bay", 6, "sea", 0),
    ("FR| Cinéma", "FR| La Maison du Phare", 7, "sea", 3),
    ("DE| Kino", "DE| Der lange Winter", 8, "hills", 3),
]
SERIES = [  # (group, show, slug, poster (scene, seed), [season: [(title, scene, seed)]])
    ("UK| Drama", "Saltmarsh Lane", "saltmarsh-lane", ("hills", 0), [
        [("Homecoming", "hills", 0), ("Low Tide", "sea", 2), ("The Ferryman's Daughter", "sea", 6)],
        [("New Neighbours", "city", 4), ("Storm Warning", "sea", 10), ("What the Tide Left", "hills", 20)]]),
    ("UK| Documentary", "Tidelines of the North", "tidelines-of-the-north", ("aurora", 0), [
        [("Islands of Light", "sea", 3), ("The Long Night", "aurora", 2), ("Birds of the Cliffs", "hills", 3),
         ("Return of the Sun", "hills", 2)]]),
    ("UK| Comedy", "The Lodgers of Kettle Street", "lodgers-of-kettle-street", ("city", 1), [
        [("Moving Day", "city", 3), ("The Thermostat", "bokeh", 0), ("Bin Night", "city", 1)],
        [("The Party Wall", "city", 8), ("A Very Long Lunch", "bokeh", 3)]]),
    ("FR| Séries", "FR| Les Voisins du Quai", "voisins-du-quai", ("city", 2), [
        [("Le Déménagement", "city", 2), ("La Fête des voisins", "bokeh", 4)]]),
]

LOOPS, SEG, FPS = 30, 6, 25
X264 = ["-c:v", "libx264", "-preset", "medium", "-profile:v", "high", "-level", "3.1", "-pix_fmt", "yuv420p", "-sc_threshold", "0"]


def pad(root, secs):
    """A soft four-chord pad (I-vi-IV-V, 4 s each) with a gentle swell: calm, and it loops every 16 s."""
    chords = [(1, 5 / 4, 3 / 2), (5 / 6, 1, 5 / 4), (2 / 3, 5 / 6, 1), (3 / 4, 15 / 16, 9 / 8)]
    env = "pow(sin(PI*mod(t,4)/4),2)"
    parts = []
    for k, ch in enumerate(chords):
        tones = "+".join(f"sin(2*PI*{root * f:.3f}*t)+0.35*sin(4*PI*{root * f:.3f}*t)" for f in ch)
        parts.append(f"between(mod(t,16),{4 * k},{4 * k + 4})*({tones})")
    e = f"0.07*{env}*({'+'.join(parts)})"
    return ["-f", "lavfi", "-i", f"aevalsrc=exprs='{e}|{e}':s=48000:d={secs}"]


def run(cmd, **kw):
    subprocess.run(cmd, check=True, **kw)


def render(art, scene, seed, secs, loop, audio, out_args, size=(1280, 720)):
    """demo_art's frames piped into ffmpeg with a pad underneath."""
    frames = subprocess.Popen(["nice", "-n", "10", art, "frames", scene, str(seed), str(size[0]), str(size[1]), str(FPS), str(secs), str(loop)],
                              stdout=subprocess.PIPE)
    run(["nice", "-n", "10", "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
         "-f", "rawvideo", "-pix_fmt", "rgba", "-s", f"{size[0]}x{size[1]}", "-r", str(FPS), "-i", "-"] + audio +
        ["-map", "0:v", "-map", "1:a"] + X264 + out_args, stdin=frames.stdout)
    frames.stdout.close()
    if frames.wait():
        raise RuntimeError(f"demo_art failed for {scene}")


def looped(folder):
    """index.m3u8: loop.m3u8's segments listed LOOPS times, a discontinuity between loops; loop.m3u8 removed."""
    lines = open(os.path.join(folder, "loop.m3u8")).read().splitlines()
    segs = [(lines[i], lines[i + 1]) for i, l in enumerate(lines) if l.startswith("#EXTINF:")]
    target = max(int(float(e[8:].split(",")[0]) + 0.999) for e, _ in segs)
    body = ["#EXTM3U", "#EXT-X-VERSION:3", f"#EXT-X-TARGETDURATION:{target}", "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-PLAYLIST-TYPE:VOD"]
    for k in range(LOOPS):
        if k:
            body.append("#EXT-X-DISCONTINUITY")
        for e, f in segs:
            body += [e, f]
    body.append("#EXT-X-ENDLIST")
    open(os.path.join(folder, "index.m3u8"), "w").write("\n".join(body) + "\n")
    os.remove(os.path.join(folder, "loop.m3u8"))


def hls_args(folder):
    return ["-f", "hls", "-hls_time", str(SEG), "-hls_playlist_type", "vod",
            "-hls_segment_filename", os.path.join(folder, "seg%03d.ts"), os.path.join(folder, "loop.m3u8")]


def live(art, slug, scene, seed, root):
    folder = os.path.join(ROOT, "hls", slug)
    shutil.rmtree(folder, ignore_errors=True); os.makedirs(folder)
    render(art, scene, seed, 120, 120, pad(root, 120),
           ["-g", "50", "-keyint_min", "50", "-crf", "28", "-maxrate", "250k", "-bufsize", "500k",
            "-c:a", "aac", "-b:a", "48k", "-ac", "2", "-t", "120"] + hls_args(folder))
    looped(folder)
    return slug


def radio(slug, root):
    folder = os.path.join(ROOT, "hls", slug)
    shutil.rmtree(folder, ignore_errors=True); os.makedirs(folder)
    run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y"] + pad(root, 128) +
        ["-c:a", "aac", "-b:a", "96k", "-ac", "2", "-t", "128"] + hls_args(folder))
    looped(folder)
    return slug


def clip(art, scene, seed, secs, root, out):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    render(art, scene, seed, secs, secs, pad(root, secs),
           ["-g", "125", "-keyint_min", "125", "-crf", "28", "-maxrate", "200k", "-bufsize", "400k",
            "-c:a", "aac", "-b:a", "48k", "-ac", "2", "-t", str(secs), "-movflags", "+faststart", out], size=(960, 540))
    return out


def art_files(art):
    img = os.path.join(ROOT, "img")
    os.makedirs(img, exist_ok=True)
    for slug, (mark, hue) in LOGOS.items():
        run([art, "logo", mark, str(hue), os.path.join(img, f"logo-{slug}.png")])
    for _, _, n, scene, seed in FILMS:
        run([art, "still", scene, str(seed), "600", "900", "11", os.path.join(img, f"poster-{n}.jpg")])
    for _, _, slug, (scene, seed), _ in SERIES:
        run([art, "still", scene, str(seed), "600", "900", "23", os.path.join(img, f"poster-{slug}.jpg")])
    for f in os.listdir(img):   # PNG logos: squeeze losslessly when the tool is there
        if f.endswith(".png") and shutil.which("optipng"):
            run(["optipng", "-quiet", "-o2", os.path.join(img, f)])


def episodes():
    for group, show, slug, _, seasons in SERIES:
        for s, eps in enumerate(seasons, 1):
            for e, (title, scene, seed) in enumerate(eps, 1):
                yield group, show, slug, s, e, title, scene, seed


def playlist(base):
    L = [f'#EXTM3U url-tvg="{base}/guide.xml.gz"']
    for group, name, tvg, stream, logo, _ in LINEUP:
        L += [f'#EXTINF:-1 tvg-id="{tvg}" tvg-name="{name}" tvg-logo="{base}/img/logo-{logo}.png" '
              f'group-title="{group}",{name}', f"{base}/hls/{stream}/index.m3u8"]
    for group, name, slug, *_ in RADIO:
        L += [f'#EXTINF:-1 tvg-id="" tvg-name="{name}" tvg-logo="{base}/img/logo-{slug}.png" radio="true" '
              f'group-title="{group}",{name}', f"{base}/hls/{slug}/index.m3u8"]
    for group, title, n, *_ in FILMS:
        L += [f'#EXTINF:-1 tvg-id="" tvg-name="{title}" tvg-logo="{base}/img/poster-{n}.jpg" group-title="{group}",{title}',
              f"{base}/hls/film-{n}.mp4"]
    # Series: each episode is a video file named "Show S01 E02 ...", which the apps gather into a show with seasons.
    for group, show, slug, s, e, title, *_ in episodes():
        name = f"{show} S{s:02d} E{e:02d} - {title}"
        L += [f'#EXTINF:-1 tvg-id="" tvg-name="{name}" tvg-logo="{base}/img/poster-{slug}.jpg" group-title="{group}",{name}',
              f"{base}/hls/series/{slug}/s{s:02d}e{e:02d}.mp4"]
    open(os.path.join(ROOT, "playlist.m3u"), "w").write("\n".join(L) + "\n")


# MARK: - The TV guide

TOWNS = ["Kellport", "Ostra", "Halden", "Pellow", "Brackwater", "Eastmere", "Westcombe", "Ravensholm", "Saltby",
         "Marrow Bay", "Linmouth", "Greyhaven", "Fernley", "Copperfield", "Ashby Cross", "Northwick"]
CLUBS = ["Rovers", "Athletic", "United", "City", "Harriers", "Wanderers", "Town", "Albion"]
FILM_TITLES = [t for g, t, *_ in FILMS if g.startswith("UK")]


class Day:
    """One channel's day: programmes added back to back from 00:00."""
    def __init__(self, date, rng):
        self.t = dt.datetime(date.year, date.month, date.day, tzinfo=dt.timezone.utc)
        self.end = self.t + dt.timedelta(days=1)
        self.rows, self.rng, self.date = [], rng, date

    def add(self, mins, title, desc, cat, sub=None):
        stop = min(self.t + dt.timedelta(minutes=mins), self.end)
        if stop > self.t:
            self.rows.append((self.t, stop, title, sub, desc, cat))
        self.t = stop

    def until(self, hour, fill):
        while self.t < self.t.replace(hour=0, minute=0) + dt.timedelta(hours=hour):
            fill()

    @property
    def hour(self):
        return self.t.hour

    @property
    def weekend(self):
        return self.date.weekday() >= 5


def clock(h):
    return ["Midnight", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Noon",
            "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven"][h]


def news_day(name, short, d, local=False):
    r = d.rng
    head = ["The day's main stories from home and abroad, with sport and the weather.",
            "The latest headlines, with reports from our correspondents and a look at the forecast.",
            "National and international news, business and sport, plus the weather for the next few days.",
            "Headlines, analysis and the stories behind them, with a full forecast."]
    feats = [("Business Brief", "Markets, money and the companies making the news, with the day's figures.", "Business"),
             ("The World Desk", "Our correspondents on the stories shaping the week around the world.", "News"),
             ("Science in Five", "New findings explained simply: this edition looks at {topic}.", "Science"),
             ("Weather Watch", "A detailed look at the week's weather, region by region.", "Weather"),
             ("Tech Window", "Gadgets, apps and the ideas behind them: {topic}.", "Technology"),
             ("Around the Isles", "Stories from coast and country, this time from {town}.", "News"),
             ("The Interview", "A long conversation with a guest from the worlds of science, art and public life.", "Talk")]
    topics = ["tides and the moon", "how bees find their way home", "the science of sleep", "batteries for the grid",
              "why the sky is blue", "ocean currents", "deep-sea creatures", "robots in farming", "the oldest trees"]
    if local:
        feats = [("Market Day", "Traders, growers and makers from the region's markets.", "Lifestyle"),
                 ("Council Matters", "Local decisions explained: roads, schools and planning in {town}.", "News"),
                 ("Riverside Weather", "The forecast for the valley and the coast.", "Weather"),
                 ("Town & Country", "Life in the towns and villages along the river, this week in {town}.", "Documentary"),
                 ("Riverside Sport Round-up", "Results and reports from local clubs, including {town} {club}.", "Sports")]
    if not local:
        d.until(6, lambda: d.add(60, f"{short} Overnight", r.choice(head), "News"))
        d.add(180, f"{short} Breakfast", "Wake up to the news, sport, weather and travel, with guests on the sofa from six.", "News")
    else:
        d.until(6, lambda: d.add(120, "Riverside Through the Night", "Pictures from around the region, with local news on the hour.", "News"))
        d.add(180, "Good Morning Riverside", "Local news, travel and weather for the start of the day, with your messages.", "News")
    while d.t < d.end:
        h = d.hour
        if local and h in (13, 18, 22):
            d.add(30, "Riverside Tonight" if h >= 18 else "Riverside at One", "The stories from the towns along the river, with local weather.", "News")
            t, desc, cat = r.choice(feats)
            d.add(30, t, desc.format(topic=r.choice(topics), town=r.choice(TOWNS), club=r.choice(CLUBS)), cat)
        elif not local and h in (13, 18, 22):
            d.add(60, f"{short} at {clock(h)}" if h != 13 else f"{short} at One",
                  r.choice(head), "News")
        else:
            d.add(30, f"{short} at {clock(h)}" if h not in (0, 12) else f"{short} at {clock(h)}", r.choice(head), "News")
            t, desc, cat = r.choice(feats)
            d.add(30, t, desc.format(topic=r.choice(topics), town=r.choice(TOWNS), club=r.choice(CLUBS)), cat)


def match(r):
    a, b = r.sample(TOWNS, 2)
    return f"{a} {r.choice(CLUBS)} v {b} {r.choice(CLUBS)}"


def sport_day(name, d, flavour):
    r = d.rng
    mags = [("The Sports Desk", "News, results and talking points from across the sporting week."),
            ("Training Ground", "Coaches and players show how it's done: drills, tactics and fitness."),
            ("Classic Matches", "A memorable game from the archive, shown in full."),
            ("Results Round-up", "Every score and every scorer, with highlights of the best goals.")]
    d.until(6, lambda: d.add(60, r.choice(["Classic Matches", "Highlights"]),
                             "Highlights and memorable moments from the archive.", "Sports"))
    d.add(60, "The Sports Desk", "The morning's sports news, with the papers and a look at the day ahead.", "Sports")
    while d.t < d.end:
        h = d.hour
        if flavour == "football" and h in (14, 19) and (d.weekend or h == 19):
            d.add(120, f"Live: {match(r)}", "Full coverage of the Harbour League fixture, with build-up and reaction.", "Sports",
                  sub="Harbour League")
        elif flavour == "outdoor" and h in (10, 15):
            ev = r.choice([("Coastal Cup Cycling", "Stage {n}: {a} to {b}, a rolling day through the hills."),
                           ("Fell Running Live", "The {a} Horseshoe: twenty miles over the tops."),
                           ("Lakeside Golf Classic", "Round {m} from the shores of Lake {a}.")])
            a, b = r.sample(TOWNS, 2)
            d.add(150, ev[0], ev[1].format(n=r.randint(1, 18), a=a, b=b, m=r.randint(1, 4)), "Sports")
        elif flavour == "water" and h in (11, 16):
            ev = r.choice([("Sailing: Round the Headlands", "Day {n} of the race round the coast, from {a} to {b}."),
                           ("Rowing: River Championships", "Heats and finals on the water at {a}."),
                           ("Open Water Swim", "The {a} Bay crossing, live from the start line.")])
            a, b = r.sample(TOWNS, 2)
            d.add(120, ev[0], ev[1].format(n=r.randint(1, 9), a=a, b=b), "Sports")
        elif h == 22:
            d.add(60, "Results Round-up", mags[3][1], "Sports")
        else:
            t, desc = r.choice(mags)
            d.add(r.choice([30, 60]), t, desc, "Sports")


def ent_day(name, d, flavour):
    r = d.rng
    day_shows = [("Supper at Six", "Quick, cheerful cooking for the week: {dish}.", "Cooking"),
                 ("The Garden Patch", "Seasonal jobs in the garden, and a visit to a walled garden near {town}.", "Lifestyle"),
                 ("Home from Home", "Three couples swap houses for a weekend in {town}.", "Lifestyle"),
                 ("Bright Sparks", "The family quiz where every answer counts.", "Quiz"),
                 ("Antiques on the Road", "Experts value treasures brought along in {town}.", "Lifestyle"),
                 ("Tidelines of the North", "Wildlife and weather on the far northern coast.", "Documentary")]
    dishes = ["one-pan suppers", "soups for cold nights", "bakes for a crowd", "fresh pasta", "curries from scratch",
              "puddings in twenty minutes", "fish on the barbecue"]
    eves = [("Saltmarsh Lane", "Drama in a small coastal town, where everyone knows everyone else's business.", "Drama"),
            ("The Lodgers of Kettle Street", "Comedy about five strangers sharing one tall, draughty house.", "Comedy"),
            ("Saturday Stand-Up" if d.weekend else "Late Laughs", "Comedians try out new material in front of a live audience.", "Comedy"),
            ("Detective Ashby", "A quiet detective, a sleepy town and a puzzle that doesn't add up.", "Drama"),
            ("Music in the Hall", "An evening of live music from the {town} concert hall.", "Music")]
    if flavour == "drama":
        day_shows = [e for e in eves if e[2] == "Drama"] + [("Detective Ashby", "The early cases, back to back.", "Drama"),
                                                             ("Halden Vale: The Making Of", "Cast and crew on making the film.", "Documentary")]
    d.until(6, lambda: d.add(60, r.choice(["Night Pictures", "Music in the Hall", "Late Laughs"]),
                             "Easy viewing through the night.", "Entertainment"))
    while d.t < d.end:
        h = d.hour
        if h in (20, 21) and r.random() < 0.6:
            film = r.choice(FILM_TITLES)
            d.add(120, film, "Film: " + {
                "The Night Ferry to Kell": "a ferry crew and their passengers wait out a storm on the last crossing of the year.",
                "Lanterns over Ostra": "two old friends meet again on the night of the city's lantern festival.",
                "Halden Vale": "a young doctor takes over a practice in a remote valley one long winter.",
                "Mabel's Second Helpings": "a retired cook reopens her seaside café, much to her family's alarm.",
                "The Spare Key Club": "neighbours who all hold each other's spare keys start a club that gets out of hand.",
                "Holiday at Pellow Bay": "a family's carefully planned week by the sea goes wonderfully wrong."}[film], "Film")
        elif h >= 18:
            show, desc, cat = r.choice(eves)
            sub = f"Series {r.randint(1, 3)}, episode {r.randint(1, 8)}" if cat in ("Drama", "Comedy") else None
            d.add(60 if cat == "Drama" else 30, show, desc.format(town=r.choice(TOWNS)), cat, sub=sub)
        else:
            show, desc, cat = r.choice(day_shows)
            d.add(r.choice([30, 60]), show, desc.format(town=r.choice(TOWNS), dish=r.choice(dishes)), cat)


FOREIGN = {
    "fr-news": ("News", "Le Journal", "Les titres de l'actualité en France et dans le monde, avec la météo.", [
        ("L'Économie en bref", "Les marchés, les entreprises et les chiffres du jour."),
        ("Météo", "Le temps qu'il fera demain, région par région."),
        ("Le Grand Entretien", "Une longue conversation avec un invité du monde des sciences ou des arts."),
        ("Le Tour des Régions", "Reportages dans les villes et villages, cette semaine en Bretagne.")]),
    "de-news": ("News", "Nordlicht Aktuell", "Die wichtigsten Nachrichten aus dem In- und Ausland, mit dem Wetter.", [
        ("Wirtschaft kompakt", "Börse, Unternehmen und die Zahlen des Tages."),
        ("Das Wetter", "Die Aussichten für die nächsten Tage."),
        ("Im Gespräch", "Ein ausführliches Gespräch mit Gästen aus Wissenschaft und Kultur."),
        ("Land und Leute", "Geschichten aus Stadt und Land.")]),
    "nl-news": ("News", "Polder Journaal", "Het belangrijkste nieuws uit binnen- en buitenland, met het weer.", [
        ("Economie Vandaag", "Beurs, bedrijven en de cijfers van de dag."),
        ("Het Weer", "Het weerbericht voor de komende dagen."),
        ("Het Gesprek", "Een lang gesprek met een gast uit wetenschap of cultuur.")]),
    "fr-sport": ("Sports", None, None, [
        ("Le Magazine du Sport", "Résultats, résumés et invités en plateau."),
        ("Voile : Tour des Caps", "Étape du jour en direct, au large des côtes."),
        ("Cyclisme : Grand Prix des Collines", "Une étape vallonnée, en direct.")]),
    "de-sport": ("Sports", None, None, [
        ("Sport am Abend", "Ergebnisse, Höhepunkte und Gäste im Studio."),
        ("Berglauf live", "Zwanzig Kilometer über die Gipfel."),
        ("Ski-Weltcup der Täler", "Riesenslalom, zweiter Durchgang.")]),
    "es-sport": ("Sports", None, None, [
        ("Resumen de la Jornada", "Todos los goles y resultados de la jornada."),
        ("Fútbol en directo", "El partido de la liga costera, con previa y análisis."),
        ("Pelota y Raqueta", "Lo mejor del tenis y el pádel de la semana.")]),
    "kids": ("Kids", None, None, [
        ("Little Lantern Stories", "Gentle bedtime stories, told with lanterns and shadows."),
        ("Puzzle Pals", "Three friends solve a puzzle in every episode."),
        ("Garden Critters", "Small creatures, big adventures at the bottom of the garden."),
        ("Sing-Along Time", "Songs to sing and dance along to.")]),
    "music": ("Music", None, None, [
        ("Night Drive Mix", "An hour of calm electronic music for the drive home."),
        ("Acoustic Sessions", "Songwriters play live in a small room."),
        ("Countdown of the Week", "The week's most played songs, counted down."),
        ("Morning Chill", "Easy music to start the day.")]),
}


def foreign_day(name, kind, d):
    r = d.rng
    cat, head, head_desc, feats = FOREIGN[kind]
    while d.t < d.end:
        if head and d.t.minute == 0:
            d.add(30, head, head_desc, cat)
        t, desc = r.choice(feats)
        d.add(r.choice([30, 60]) if head else r.choice([30, 60, 90]), t, desc,
              "Sports" if cat == "Sports" else ("Children" if cat == "Kids" else cat))


def guide(base, days):
    start = dt.datetime.now(dt.timezone.utc).date() - dt.timedelta(days=2)
    path = os.path.join(ROOT, "guide.xml.gz")
    count = 0
    fmt = lambda t: t.strftime("%Y%m%d%H%M%S +0000")
    with open(path, "wb") as raw, gzip.GzipFile(fileobj=raw, mode="wb", compresslevel=9, mtime=0, filename="") as gz:
        w = lambda s: gz.write(s.encode())
        w('<?xml version="1.0" encoding="UTF-8"?>\n<tv generator-info-name="ElBee demo">\n')
        guided = [(name, tvg, logo, kind) for _, name, tvg, _, logo, kind in LINEUP if kind]
        for name, tvg, logo, _ in guided:
            w(f'<channel id="{tvg}"><display-name>{escape(name)}</display-name>'
              f'<icon src={quoteattr(f"{base}/img/logo-{logo}.png")}/></channel>\n')
        for name, tvg, _, kind in guided:
            lang = kind[:2] if kind[2:3] == "-" else "en"
            for k in range(days):
                date = start + dt.timedelta(days=k)
                seed = int.from_bytes(hashlib.sha1(f"{tvg}:{date.isoformat()}".encode()).digest()[:8], "big")
                d = Day(date, random.Random(seed))
                {"news1": lambda: news_day(name, "Northlight News", d), "news2": lambda: news_day(name, "Cobalt News", d),
                 "ch0001": lambda: news_day(name, "Riverside News", d, local=True),
                 "sports1": lambda: sport_day(name, d, "football"), "sports2": lambda: sport_day(name, d, "outdoor"),
                 "ch0002": lambda: sport_day(name, d, "water"),
                 "ch0003": lambda: ent_day(name, d, "general"), "ch0004": lambda: ent_day(name, d, "drama")
                 }.get(kind, lambda: foreign_day(name, kind, d))()
                for a, b, title, sub, desc, cat in d.rows:
                    w(f'<programme start="{fmt(a)}" stop="{fmt(b)}" channel="{tvg}"><title lang="{lang}">{escape(title)}</title>'
                      + (f'<sub-title lang="{lang}">{escape(sub)}</sub-title>' if sub else "")
                      + f'<desc lang="{lang}">{escape(desc)}</desc><category lang="en">{cat}</category></programme>\n')
                    count += 1
        w("</tv>\n")
    last = start + dt.timedelta(days=days - 1)
    print(f"guide: {count} programmes, {start} to {last} (UTC); {os.path.getsize(path) // 1024} KB. Remake it before {last}.")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="https://elbeehq.github.io/elbee-player-demo")
    ap.add_argument("--only", nargs="*", default=["guide", "art", "live", "radio", "films", "series"])
    ap.add_argument("--days", type=int, default=400)
    ap.add_argument("--jobs", type=int, default=6)
    a = ap.parse_args()
    base = a.base.rstrip("/")
    playlist(base)
    if "guide" in a.only:
        guide(base, a.days)
    if not set(a.only) - {"guide"}:
        return
    work = tempfile.mkdtemp()
    art = os.path.join(work, "demo_art")
    run(["swiftc", "-O", os.path.join(HERE, "demo_art.swift"), "-o", art])
    if "art" in a.only:
        art_files(art)
    jobs = []
    with cf.ThreadPoolExecutor(a.jobs) as pool:
        if "live" in a.only:
            want = os.environ.get("STREAMS", "").split(",") if os.environ.get("STREAMS") else None
            jobs += [pool.submit(live, art, slug, scene, seed, root) for slug, scene, seed, root in STREAMS if not want or slug in want]
        if "radio" in a.only:
            jobs += [pool.submit(radio, slug, root) for _, _, slug, root in RADIO]
        if "films" in a.only:
            want = [int(x) for x in os.environ["FILMS"].split(",")] if os.environ.get("FILMS") else None
            jobs += [pool.submit(clip, art, scene, seed, 90, 165 + 11 * n, os.path.join(ROOT, "hls", f"film-{n}.mp4"))
                     for _, _, n, scene, seed in FILMS if not want or n in want]
        if "series" in a.only:
            only = os.environ.get("SHOWS", "").split(",") if os.environ.get("SHOWS") else None
            jobs += [pool.submit(clip, art, scene, seed, 40, 174 + 9 * e,
                                 os.path.join(ROOT, "hls", "series", slug, f"s{s:02d}e{e:02d}.mp4"))
                     for _, _, slug, s, e, _, scene, seed in episodes() if not only or slug in only]
        for j in cf.as_completed(jobs):
            print("made", j.result(), flush=True)
    shutil.rmtree(work)


if __name__ == "__main__":
    main()
