# ElBee Player demo media

Made-up channels, films, series, radio and a TV guide for trying [ElBee Player](https://elbeehq.com/player)
(for example by app-store reviewers). Every name, picture, video and sound here was made for this demo by
`tools/make_demo.py` and `tools/demo_art.swift`: there are no real channels, programmes, brands or people, and no
broadcast content.

Playlist: <https://elbeehq.github.io/elbee-player-demo/playlist.m3u>

- 19 live channels in UK, French, German, Spanish and Dutch categories and two with no country (Kids, Music), with
  a TV guide; some are provider-style versions of another ("FHD", "[Backup]"). 2 radio stations.
- 8 films and 4 series with seasons and episodes, in English, French and German (episodes are named "Show S01 E02 - Title")

The guide is a fixed file covering about 13 months; `tools/make_demo.py` prints its last day. Before then, run
`tools/make_demo.py --only guide` and publish the new `guide.xml.gz`. The addresses and channel ids never change.
