# Pinyin Peek for iPhone

Point the camera at Chinese, read pinyin, glosses and translations over the
characters. Nothing leaves the phone.

The iOS port of [skomae/pinyin-peek](https://github.com/skomae/pinyin-peek)
(Android). The Chinese word stack — dictionary, segmentation, pinyin — and the
on-device translation service are ported from
[skomae/voicepad-apple](https://github.com/skomae/voicepad-apple); the camera
flow, the sentence splitter and the translation rules are ported from the
Android app.

## What it does

- **Camera** — point at Chinese, press the shutter. The photo freezes and
  every coordinate in the app lives in its pixels, turned upright.
- **Selection** — drag a box over an area: it is read with the Vision
  framework, words are cut with `NLTokenizer`, each character carries pinyin
  and each word a gloss, drawn right over the source characters.
- **Whole image** — read and translate the entire photo: the lines are split
  into sentences natively (by punctuation where the text carries any, by
  layout where it doesn't), every sentence gets a numbered badge on the
  photo, and each sentence is translated on its own — an engine given one
  complete sentence translates it far better than the same text glued into a
  wall. The bar fills in one sentence at a time. Bare prices ("2元", "5元/3个")
  are dropped from the sentences: everyone knows what they say; an item line
  that carries its price ("糯米鸡4元") stays.
- **Pinned reads** — what the text is made of and which way it runs is decided
  once per selection and then held, so a later look that reads differently
  can't flip the translation engine or re-lay-out the overlay mid-read.
- **Translation memory** — re-reading an area costs nothing: sentences already
  translated come back from memory in the same frame, never a blank bar.

## On-device, all of it

- **Recognition**: the Vision framework (replaces ML Kit), read with a
  confidence floor so blocks that barely cleared the detector don't blink.
- **Words, meanings, pinyin**: a bundled CC-CEDICT dictionary (`zh_dict.dat`,
  4 MB — nothing to download), `NLTokenizer` segmentation, ICU Han–Latin
  readings. The same stack VoicePad uses.
- **Translation**: Apple's Translation framework, Chinese → English. The
  language pack downloads the first time it's needed (iOS asks first); after
  that it works offline. Needs iOS 18+ for translation; on iOS 17 the app
  still reads and glosses, and says so when translation is asked for.

## Build, test, verify

```sh
xcodegen generate
xcodebuild test -project PinyinPeek.xcodeproj -scheme PinyinPeek \
  -destination 'platform=iOS Simulator,name=iPhone Air'
```

The test target compiles the pure model code directly (no host app), the way
voicepad-apple does: the sentence splitter (including the price rule), the
source pin, the translation memory, the sentence-translation sequencing, the
gloss picker, and a real Vision smoke test over a rendered menu sample.

Simulator verification hook (DEBUG only):

```sh
xcrun simctl launch booted com.skomae.pinyinpeek -AppOpenSample -AppAutoWhole
```

opens the bundled menu photo on the frozen screen and reads it whole — the
same flow the on-device menu test drove on Android.

## Ported, and deliberately not (yet)

- The annotation stabilizer and the multi-pass reading ranking are ML Kit
  noise control; Vision is deterministic for a given crop, so one honest
  reading is the whole story.
- Saved words, the dictionary screen, the Pleco hand-off, the floating-button
  reader and last-view memory are Android-side features not ported yet.