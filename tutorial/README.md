# SMOG tutorial video

**`SMOG-Tutorial.mp4`** is a narrated walk-through of SMOG, recorded against the demo database (`SMOG_Demo`) while
signed in as Steven Mackay (`smackay`, Administrator), so every module is shown.

It runs 7½ minutes, at 1920 × 1080.

| Starts at | Part | What it shows |
|---|---|---|
| 0:00 | Introduction | The sign-in screen |
| 0:35 | 1. Reset your password | Forgot password, the e-mailed reset code, choosing a new password, then two-step sign-in and the dashboard |
| 1:44 | 2. Licenses, permits, fees and violations | A new license application (advanced one step), a new permit application, its $750 application fee posted to the receipt ledger, and a notice of violation |
| 4:13 | 3. The permit clock and permit history | Pausing and restarting the workflow, the pause and restart history, the workflow history tab, and the permit history of a site renewed twice |
| 5:19 | 4. Managing roles | The role matrix, and a new role limited to three counties |
| 6:05 | 5. Managing users | Searching and filtering accounts, and adding a user with the new role |
| 6:46 | 6. The audit log | Filtering activity by user, and the unusual-activity findings |

| File | What it is |
|---|---|
| `SMOG-Tutorial.mp4` | The video, with **closed captions** built in (an English subtitle track; turn on subtitles in your player) |
| `SMOG-Tutorial.srt` | The same captions as a separate file, for players or sites that need one |
| `SMOG-Tutorial-chapters.txt` | The start time of each part (the table above) |
| `build\` | The scripts that make the video |

The narration voice is Microsoft Edge's "Ava" neural voice (`en-US-AvaMultilingualNeural`). The chapter times are
in a text file rather than inside the MP4, because ffmpeg 9 writes a broken chapter list into an MP4 that also
has captions.

## What recording it changes in SMOG_Demo

The video is made by really doing each step, so the demo database keeps what was entered:

- **License** "Catoctin Ridge Aggregates LLC" (at Staff Review) and **permit** "Catoctin Ridge Stone Quarry"
  (at Staff Review, with one pause and restart in its history)
- A **$750 permit application fee** receipt and a **$2,500 notice of violation** for that permit
- The role **Western Field Inspector** (`WEST_INSPECTOR`) and the user **Jordan Ellis** (`jellis`)
- **`smackay`'s password is changed** by the reset in part 1

The new passwords for `smackay` and `jellis` are written to `src\Smog.Web\App_Data\Demo-sign-ins.json`, so that
file stays correct.

## Making it again

The video is built entirely by `build\make_tutorial.py`. It starts SMOG against `SMOG_Demo`, drives Chrome through
the steps in `build\scenes.py`, records it, voices the narration and puts it all together with ffmpeg.

You need: Python 3.11 or later, Google Chrome, ffmpeg, the .NET 9 SDK, `sqlcmd`, the `SMOG_Demo` database
(see `src\demo\README.md`) and the `ConnectionStrings:Smog` user secret (see `docs\user-secrets.md`). Then:

```powershell
python -m pip install edge-tts playwright
python tutorial\build\make_tutorial.py
```

It takes about 15 minutes. Build the demo database again first (`src\demo\New-DemoDatabase.ps1 -Recreate`) so the
role, user and records it creates do not already exist.

- **To change what is said**, edit `LINES` in `build\scenes.py`. **To change what happens on screen**, edit the
  chapter functions below it.
- `--dry` runs through the steps quickly without recording, to check they still work.
- `--chapters 4,5` records only some parts.

The script points SMOG at `SMOG_Demo` only for its own run, through environment variables. Your user secrets are
not changed. In Development, SMOG writes sign-in and reset codes to its log instead of e-mailing them, and the
script reads them from there.
