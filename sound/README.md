# sound

An equalizer, local files as samples, and the Mac's speaker. Samples are interleaved stereo `f32` at 44,100 Hz everywhere.

```blood
provide { sound.Mac } {
    let song = sound.File.open("song.mp3")?     // MP3, AAC, ALAC, FLAC, WAV, AIFF
    defer song.close()
    let speaker = sound.Speaker.open(sound.ROOM)?   // paused; room for 200 ms
    defer speaker.close()
    let eq = sound.Eq.new()
    eq.set_preset(.Bass)

    let block: Vec<f32> = Vec.filled(4096, 0.0)
    let n = song.read(mut block)?               // frames; 0 at the end
    eq.process(mut block.items.slice_mut(0, n * 2))
    let took = speaker.write(block[..n * 2])    // never waits; write the rest later
    speaker.resume()
    let at = speaker.heard()                    // frames really heard
}
```

- **`eq/`** is pure: ten bands (60 Hz to 16 kHz, at Winamp's centres: 60, 170, 310, 600, 1K, 3K, 6K, 12K, 14K, 16K), a preamp, twelve presets, and a limiter behind them. Bands glide, so
  nothing clicks. Flat changes no bit. `Curve.response_db(hz)` is the curve to draw.
- **`files/`** reads samples through macOS (`File`), and tags, cover and lyrics by itself (`read_tags`, `read_folder`).
- **`speaker/`**: `write`, `pause`, `resume`, `flush`, `finish`, `volume`, `balance`, `heard`, `state`. After a seek or for another
  song: `flush`, then write. `heard` counts from the last flush. At the end of the last song: `finish`.
- **`tap/`** is another process's sound, for playing through Spotify's Soloist: taken before it is heard, passed through
  equalizer and speaker, kept nowhere. `CaptureCheck` asks macOS for permission, `Tap.open(pid)` and `Tap.flow` do the
  rest. A refusal, a failure or our own crash leaves that process audible by itself. macOS 14.2 or later.
- **`tone/`** is all that on the command line: `blood build tone.main -o tone && ./tone --help`.

## Good to know

- What is written to the speaker is heard after what already waits there. So the equalizer answers that much later:
  give `Speaker.open` less room for quicker, more for safer.
- `volume` is a plain factor. For a slider, its square or cube feels even.
- `balance` is stereo pan: `0.0` hard left, `0.5` centred (unity on both channels), `1.0` hard right, and `0.25` left unity with right at half. It glides in about 20 ms without clicks and multiplies with `volume`.
- `brief_tag_label(path)` returns `"Artist - Title"`, title only, artist only, or `""` when untagged — never the file name.
- `File`, `Speaker` are linear: the compiler asks for `close`.
- Seeks go straight to the container position and skip only a fixed run-up (`RUN_UP` ≈ 93 ms of frames, aligned to the rate ratio), never from frame 0.
- After a jump, AAC plays from the exact target frame and matches sequential decoding bit for bit on normal mid-file seeks (within `0.02` lossy end-of-stream flush rounding if a read runs to EOF right after a jump); every other format is the same to the bit.
- A folder's lengths come from headers. An MP3 or `.aac` without one is reckoned; `File.length` is exact.

## Checks

`blood test sound` needs `ffmpeg`. `mac/check.sh` proves that the audio callback can't block and that its threads don't
race, and plays through 248 ways in which headphones can vanish, against a made-up Core Audio; the tap goes through its life and every failing call the same way. Neither opens a device,
makes a sound or makes a real tap: that would put macOS's question in front of whoever sits there. What needs a person and a device is `tone play`: heard clean on Bluetooth
headphones in December 2026; switching outputs and headphones while it plays was not tried.
