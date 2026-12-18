# WheelCycle

Scroll up and down through a list of spells on one pair of keys. Good for aspects, stances, auras, or anything else
you swap between often, without giving each one its own button.

- Make as many **sets** as you like, per character. Each set has its own up/down keys (Shift + mouse wheel by default).
- A small bar shows the previous, current and next spell in the set.
- Sets built from your stance bar stay in sync with the stance you're actually in, even in combat.
- Works with [BlizzFade](https://github.com/jdrobertso/blizzfade) (optional) so the bars can fade like the rest of your UI.

## Commands

- `/wc` - open the options
- `/wc list` - show your sets
- `/wc new <set>`, `/wc delete <set>`
- `/wc add <set> <spell>`, `/wc remove <set> <number or spell>`
- `/wc stances <set>` - fill a set from your stance bar
- `/wc keys <set> <upKey> <downKey>`

## Installing by hand

Download the latest release zip and extract the folder into `World of Warcraft\_forever_\Interface\AddOns`.

## Releasing

Push a version tag (for example `git tag v1.0.1 && git push --tags`). The GitHub Action packages the addon with the
BigWigs packager and uploads it to CurseForge, once the repository has a `CF_API_KEY` secret and the TOC has an
`## X-Curse-Project-ID:` line.
