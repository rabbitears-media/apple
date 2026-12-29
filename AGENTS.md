@~/.agents/instructions/agents.md
@./README.md
@./memory.md
@../server/AGENTS.md

- macOS distribution: the Mac app is sandboxed and goes to the App Store as
  the iOS and Apple TV apps do; no DMG, notarization or Sparkle.
- Each top-level directory owns its tooling; the root `Makefile` fans the
  standard targets out to them.
- Red-green: write the failing test first, then the minimum code. Unit and
  simulator UI tests are both first class. Judge coverage by the defects
  caught at seams: the API boundary, device capability parsing, playback
  and downloads against a real server.
- Comments explain intent, invariants and side effects of non-obvious code.
  Never what the code does, never history or rationale.
- No Markdown beyond `README.md`, `AGENTS.md`, `memory.md` and
  `docs/manual-checks.md`. No ADRs, no decision logs.
- Never edit `openapi.yaml` or `apple/api/Sources/RabbitEarsAPI/Generated`:
  `make spec` replaces the first and `make generate` writes the second.
  `ActionQueue.apiVersion` is the spec's `info.version`, the API the apps
  call. `ActionQueue.replayVersion` is the oldest server release whose
  replayed requests the action queue builds alike; every batch carries it,
  and a server older than it is still read but refuses the queue, so the
  apps ask for a server update. Nothing generates it: when
  `apple/scripts/test-replay-version.sh` fails, set it and
  `replayFingerprint` to the values the script names.
- A server release that changes the sync schema needs
  `apple/scripts/replica-schema.sh <snapshot.sqlite>` run on a snapshot of
  that server's seeded test fixture, which the Android checkout keeps as
  `app/src/test/resources/replica/snapshot.sqlite.gz`. It rewrites
  `apple/tests/unit/ReplicaSchema.swift` and
  `apple/sources/kit/ReplicaShipped.swift`, which are never edited by hand.
  Stale, `make -C macos test-integration` fails on the drift.
- Client/server compatibility, as `../server/AGENTS.md` defines it:
  - Readers tolerate. An unknown field is ignored, an unknown enum value
    reads as `unknown` (`OpenEnum`), a replica row holding one is skipped,
    and a sync page's unknown table or column is passed over. An absent
    optional field means its documented default.
  - Failures stay local. A part of an answer that does not read takes its
    default or turns off only what needs it, and goes to the server's Logs
    through `ErrorReporter`. Launch and sign-in need only Me's device,
    account, active profile and profiles (`LenientMeMiddleware`); nothing
    else fails them, signs out or shows an error.
  - Writers do not assume. Something new is sent only to a server whose
    Health lists its feature: declare it in `ServerFeature.known` with the
    release that introduced it and ask `ServerEndpoint.features`. A new
    response field is detected by its presence.
  - No version comparison gates anything but the floor,
    `ActionQueue.replayVersion`; `ServerFeaturesTests` fails on a feature
    gate at or below it.
  - `apple/tests/contract/` holds recorded answers and snapshots of the
    oldest supported server (`0.60.0`), the built-for one (`current`) and a
    `future` one, which `ContractFixtureTests` reads through the kit. The
    server's `make -C server fixtures` records `current` and `future` into
    its `server/build/contract-fixtures/`; copy them in with each new
    `openapi.yaml`. The oldest set is recorded from a server at
    `replayVersion` and replaced, with `ContractSet.oldest`, when it moves.
- Only the owner sets `M.m`, in `MARKETING_VERSION` in `apple/version.yaml`;
  nothing automated raises it. `N` is never committed: the release stamps it
  as `CURRENT_PROJECT_VERSION`.
- Store temporal values as UTC instants.
