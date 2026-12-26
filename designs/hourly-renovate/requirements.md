# Requirements: every pin moves within hours of a merge

**Status:** Proposed. **Level:** full, because it gives a job write credentials (B5).
**Item:** [tommystandards/marketplace#64](https://github.com/tommystandards/marketplace/issues/64)

- **Problem:** Mend decides when its hosted Renovate runs. On 23 and 24 Dec 2026 merged fixes waited 4 h 48 min to be
  pinned, and passing updates in private repositories waited 15 to 18 hours to merge.
- **For:** every session and repository that loads `tommystandards` or `tjentic` pins.
- **Goals:** one hourly job runs Renovate itself across every repository of both organizations (decided by the owner,
  24 Dec 2026).
- **Non-goals:** moving a pin within seconds of a merge.
- **Constraints:** no script of our own, nothing added to each repository, and no private content in a public log.
- **Done when:** a publisher's merge is pinned in a public repository within about an hour and a half and in a private
  one within about two and a half, except plugin-template's own pins, which move at night; a new repository is covered with no setup; a failed run emails the owner.
- **Open question:** none.
