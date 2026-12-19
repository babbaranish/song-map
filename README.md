# Song Map

<img src="icon.png" width="96" alt="">

A native Mac music player that puts your own songs on a wall of covers, placed by how they sound: calm to energetic across, sad to happy up. Click a cover and music that feels similar keeps playing.

Everything happens on your Mac. No account, no server, no tracking.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/wall-dark.jpg">
  <img src="docs/wall-light.jpg" alt="The wall: hundreds of album covers, with a large card for the playing song, its controls, waveform and the next songs">
</picture>

| Lyrics | Party screen |
|---|---|
| ![Lyrics open beside the wall](docs/lyrics.jpg) | ![Large cover, title and the current lyric line](docs/party.jpg) |

<img src="docs/mini.png" width="340" alt="The mini player">

<sub>The songs and covers in these pictures are made up for the demo.</sub>

## Features

**Listening by mood**
- A wall of all your songs, placed by their audio, not by tags or genres
- Plays on with the nearest song you have not heard yet
- **Travel**: pick a destination and the mood changes step by step on the way
- **Right now**: something for this time of day, learned from what you play and skip
- Drag a song to correct its mood, with undo

**Playing**
- Songs fade into each other, and mix on the beat when their tempos are close
- Waveform seek bar that shows the drops and quiet parts
- Lyrics, line by line when they have times
- Volume, media keys and a sleep timer that fades out

**Your library**
- Search, favourites, playlists and folders
- Save any group of covers as a playlist
- New songs appear by themselves
- Library check for duplicates, damaged files and muffled audio. It only reports, it never deletes
- Your month in music

**Screens**
- Light and dark, following your Mac
- Mini player
- Party screen, with the seek bar
- Settings for light or dark, how songs blend, the music folder and listening history

**For video makers**
- **Reel clip**: finds a 15 to 22 second part that loops cleanly and saves it as WAV

## Install

Needs macOS 15 or later on a Mac with Apple silicon.

1. Download `Song-Map.zip` from the [latest release](../../releases/latest) and open it.
2. Move **Song Map** to your Applications folder and open it.
3. The app is not notarized by Apple, so macOS blocks it the first time. Go to System Settings, Privacy & Security, and click **Open Anyway**.

## How to use

| To do this | Do this |
|---|---|
| Play a song | Click its cover. Point at a cover first to see what it is. |
| Jump inside a song | Click or drag on the waveform. |
| Play a whole mood | Drag a box across covers, then **Play these**. |
| Make a playlist | Drag a box across covers, type a name, then **Save playlist**. |
| Change mood slowly | Press **Travel** on the playing card, then click the cover you want to end at. |
| Get a pick for this moment | Press **Right now** at the top. |
| Fix a wrong mood | Drag the big playing cover to where the song belongs. |
| Make a loop for a reel | Press **Reel clip**, listen to the loop, then **Save clip**. |
| See lyrics | Press **Lyrics**. The button shows when the song has them, in the file or in an `.lrc` file with the same name next to it. |
| Show one playlist, a folder or favourites | Open the **Everything** menu at the top left. |
| Open the mini player, party screen, your month, library check or sleep timer | Open the **···** menu at the top right. |
| Change settings | Press ⌘, or open the **···** menu. |
| Use another music folder | Settings, Music folder, **Choose…** |
| Add music | Put the files in your Music folder. They show up a few seconds later. |

## Your music

Song Map reads FLAC, WAV, MP3, M4A, AAC and AIFF files in your Music folder (or another one you choose in Settings), including subfolders. The first scan takes about 20 seconds for 1,000 songs.

It never changes, moves or deletes your songs. It only adds:

| What | Where |
|---|---|
| Playlists you save (`.m3u`) | `Playlists` in your music folder |
| Reel clips | `Reel Clips` in your music folder |
| Its own data (analysis, favourites, listening history) | `~/Library/Application Support/SongMap` |

How happy or sad a song is can only be estimated from its sound. It is least reliable at telling romantic songs from sad ones.

## Keys

| Key | Does |
|---|---|
| Space or ⌘P | Play or pause |
| Arrows, then Return | Move over the covers, play one |
| Esc | Let go of a group, or stop choosing a destination |
| ⌘→ ⌘← | Next, previous |
| ⌘↑ ⌘↓ | Louder, quieter |
| ⌘F | Find a song |
| ⌘L | Favourite |
| ⌘N | Something for right now |
| ⌘G | Party screen |
| ⌘R | Look for new songs |
| ⌘, | Settings |

## Build it yourself

Needs Swift 6 (Xcode or the Command Line Tools).

```sh
./build.sh                                    # makes dist/Song Map.app
. ./sdk.sh && swift run -c release check      # checks the analysis code
./selftest.sh                                 # drives the real app, muted, on a clone of your Music folder
```

`selftest.sh` needs a few hundred songs in `~/Music`, some of them with lyrics.

| Folder | What is in it |
|---|---|
| `Sources/SongMapCore` | Audio analysis, moods, beats, clips, library |
| `Sources/SongMap` | The app: wall, playback, panels |
| `Sources/check` | Checks for the core |
