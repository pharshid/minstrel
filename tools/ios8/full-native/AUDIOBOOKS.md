# Local audiobook playback

The Library → More → Audiobooks flow opens local M4B and MP3 files and [ABZ audiobook archives](ABZ.md) from Downloads and the app's Documents directory. Discovery shows at most 500 regular files; each audiobook has its own saved source-time position and speed. Playback does not start when a file opens.

## Controls and lifecycle

The player provides Play/Pause, a whole-file position slider, 15-second backward/forward skips, a 0.5–2× speed chooser, elapsed/total source time, and up to 2,000 embedded chapter markers. The slider maps its normalized value through the loaded player's finite duration. Positions are saved after seeking, speed changes, and pauses, and every five seconds while playing. Reopening at or beyond the duration starts at the beginning.

Playback uses the existing RBAudioSessionCoordinator to acquire the app's playback session. Entering the audiobook browser pauses EPUB narration and clears its MediaPlayer metadata and remote commands. EPUB play, seek, toggle, and rate requests are ignored while the browser is in the navigation stack. Returning to Library restores the paused EPUB's metadata and commands; it does not resume narration automatically.

This implementation plays in the foreground. Leaving a player page, leaving the app, an interruption beginning, or an output device disappearing pauses and saves the audiobook. An interruption ending does not resume it automatically. After an audio-services reset the decoder is recreated and remains paused. Loading retains its file lease through metadata work and uses a generation check, so a completed load cannot reattach audio to a dismissed page. Once the player and pending loads finish, any extracted ABZ track is released. File identity is checked before and after metadata loading and before starting playback.

For standalone files, the position key uses directory name, filename, inode, size, and modification time. ABZ tracks use stable source-archive identity plus member path, independent of temporary extraction paths. Replacing or modifying a file deliberately invalidates its saved position. Device identifiers are excluded from the key. Physical reboot persistence still needs verification on the target iPad.

## Verification

The shared host regression runner includes `test-audiobook-time.c`, covering saved-position bounds and slider mapping at zero, duration, beyond bounds, and non-finite inputs. The Objective-C player and lifecycle integration compile in the ARMv7 build. Compilation does not establish playback, touch, accessibility, or hardware behavior.

The pending iPad acceptance pass should open a local M4B and MP3, seek to a fractional position, change speed, pause, reopen, and confirm the exact source-time resume. It should also exercise close-during-load, return-to-Library media controls, background/foreground transitions, headphone removal, a real interruption, and VoiceOver adjustment of the slider. Verify that EPUB listening and reading anchors stay unchanged while using the standalone player.

Background/lock-screen audiobook playback, audiobook remote commands, cover art, automatic progression between ABZ tracks and grouping loose files into a book remain separate work. The native OPDS browser can acquire supported MP3/M4B files, which appear here after returning to the browser; it does not stream them or acquire ABZ archives.
