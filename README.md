# scap

A command-line tool for recording system audio on macOS.

- Requires macOS 15.4 or later
- Notarized by Apple

## Installation

### Install Script

```bash
curl -fsSL https://github.com/skw398/scap/releases/download/1.0.0/install.sh | bash
```

### Other Options

<details>
<summary>Download Binary Manually</summary>

Download [scap.zip](https://github.com/skw398/scap/releases/download/1.0.0/scap.zip), extract it, and place `scap` anywhere on your `PATH` (e.g. `/usr/local/bin`).

</details>

<details>
<summary>Build from Source</summary>

Clone the repository and run the build command. A Swift 6.3 toolchain is required.

```bash
swift build -c release
```

The built binary is written to `./.build/release/scap`. Place it anywhere on your `PATH` (e.g. `/usr/local/bin`).

</details>

## Usage

### Record　to File

```bash
scap
```

Press `Ctrl+C` to stop. The recording is saved to `~/Desktop` by default.

> [!NOTE]
> On the first recording attempt, macOS will show a dialog to grant system audio recording permission. If denied or disabled later, enable `System Audio Recording Only` for your terminal app in `System Settings > Privacy & Security`.

#### Specify an output file or directory:

```bash
scap ~/Music/scap/recording.m4a
scap .
```

#### Manage the default output directory:

```bash
scap config set output-dir ~/Music
scap config unset output-dir
scap config get output-dir
```

Configuration is saved to `~/.config/scap/config.json`.

### Write raw PCM to stdout

`scap -` writes raw PCM to stdout at 48kHz stereo.

For example, to pipe it into `ffmpeg`:

```bash
scap - | ffmpeg -f f32le -ar 48000 -ac 2 -i - output.wav
```

## Uninstall

```bash
scap uninstall
```

## License

[MIT](LICENSE)
