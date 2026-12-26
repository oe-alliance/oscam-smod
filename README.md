oscam-smod
==========

This variant of oscam combines the benefits of
- the original oscam trunk (https://git.streamboard.info/common/oscam)
- Gorgone's modern interface
and
- oscam-emu (https://github.com/oscam-mirror/oscam-emu)
- auto-configuration for many cards incl. HD+, Sky DE, TivuSat, ...  (WITH_CARDLIST)

Branches
--------
- `master` (default): Nagra CAK7 (Merlin) code exactly as in oscam trunk. This is the recommended branch.
- `oscam-smod-family-cak7`: like `master`, but with the Nagra CAK7 (Merlin) core frozen at the family forum patch as of December 2022 (`patches-ahead/0006-CAK7.patch`). Kept in sync with trunk in the same way, see below.
- `r11720-emu798`: old state of `master` (trunk r11720, emu 798), no longer updated

The family CAK7 branch
----------------------
oscam-smod used the CAK7 patch from the family forum before trunk supported CAK7 at all, and kept it
because it ran more reliably than the implementation trunk had at that time. In March 2024 trunk replaced
its own implementation with a later version of the same code (oscam commit 99e398718 "added cak7 patch")
and has developed it further since. `master` contains that code.

`oscam-smod-family-cak7` keeps `reader-nagracak7.c` and `reader-nagra-common.c` as they were in
oscam-smod at the end of 2022. Apart from a few lines of glue, everything else follows trunk exactly
as in `master`. The frozen core does not receive the CAK7 fixes and features trunk has added since,
for example

- fixes trunk made for individual cards (for example HD05, Tivusat and Vodafone D08)
- EMM filters on Seca/Nagra cards and the automatic entitlement refresh
- the reader options `headermode` and `cwekey8` to `cwekey16`, which are accepted but have no effect here
- selection of the CWPK by the index the card reports (this branch always uses `cwekey0`)

The reader option `autype` only exists in this branch.

`master` is the recommended branch. `oscam-smod-family-cak7` is kept in sync with trunk for the time
being. If a CAK7 card works with it but not with `master`, please open an issue.

Updating from trunk
-------------------
oscam-smod follows trunk via the oscam-emu mirror, which carries the emulator on top of trunk:

    scripts/git-up.sh

Wiki
----
https://git.streamboard.info/common/oscam/-/wikis/home

License
-------
Licensed under the GNU General Public License. See [COPYING](COPYING) for details.
