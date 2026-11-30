# Contributing to the Pesa Clarity app

Thank you for helping. The organisation-wide code of conduct, security policy and contributor terms live in [pesaclarity/.github](https://github.com/pesaclarity/.github); please read them first. Report security issues privately as described there, not in public issues.

## Set up

1. Install Flutter stable (3.50 or later). For device builds, install the Android SDK and JDK 17.
2. `flutter pub get`
3. `dart run build_runner build --delete-conflicting-outputs` (re-run after changing Drift tables)
4. `flutter run --flavor foss`

## Checks run on your machine

GitHub only builds and releases; the checks run locally. Once per clone, run:

```sh
tool/setup-hooks
```

Then every `git push` first checks that each commit being pushed has a [Conventional Commits](https://www.conventionalcommits.org) title, and runs `tool/check`: formatting, `flutter analyze --fatal-infos --fatal-warnings`, the layers and duplication checks (see [Architecture](#architecture)), the whole test suite (a few minutes), an [OSV-Scanner](https://google.github.io/osv-scanner/) dependency scan, and the UI flows when your branch changes them. A step whose tool is not installed is skipped with a notice saying how to install it.

- `tool/check --fast`: formatting, analysis, the layers and duplication checks and the quick tests, in under a minute. Handy while you work.
- `tool/check --deps`: only the dependency scan. Run it now and then; new advisories appear without any change here.
- `tool/check --ui`: only the UI flows (below).

Versions, test folders and the title rule are in `tool/check.env`. In an emergency, `git push --no-verify` skips the hook; run `tool/check` soon after.

## UI flows

The [Maestro](https://maestro.mobile.dev) flows in `.maestro/` drive the app on a device and save screenshots. `tool/check` runs them when your branch changes them, and `tool/check --ui` runs them any time; it builds and installs the app itself. To run them by hand:

1. Install the Maestro CLI (the version is in `tool/check.env`) and start an Android emulator or connect a test phone with USB debugging on.
2. Build and install the app:

   ```sh
   flutter build apk --debug --flavor foss
   adb install -r build/app/outputs/flutter-apk/app-foss-debug.apk
   ```

3. Run every flow in light and dark mode: `./tool/run_ui_flows.sh`. Reports and screenshots land in `build/maestro/<theme>/`. To run one flow, use `maestro test -e THEME=light .maestro/tab-plan.yaml`. The onboarding flow runs first; if it fails, the rest of that theme is skipped and `./tool/ui_diagnostics.sh` saves logcat, a screenshot and the view hierarchy to `build/maestro/diagnostics/`.

Keep flow `name:` values free of `< > : " | ? * \`, because Maestro names output folders after them.

Select widgets with `id:` and add new identifiers to `lib/src/shared/semantic_ids.dart` and its widget test. Keep screenshot names stable; reviewers compare them across runs.

## Ground rules

- **Synthetic data only.** Never commit real SMS, statements, names or phone numbers. Use obviously fake values such as `0700 000 000`.
- **Money is integer minor units.** Use `Money`; never store or calculate amounts as `double`.
- **Nothing leaves the phone** unless the spec says so. New network calls, permissions or SDKs need an issue and agreement first.
- **The `foss` flavour stays free of Google services.** Anything that needs them must be gated on `AppFlavor.allowsGoogleServices` and kept out of the `foss` build.
- **Database changes** bump `schemaVersion` and add a migration.
- Keep comments for the non-obvious *why*; keep public APIs documented.

## Architecture

The code is in layers, and an inner layer knows nothing of an outer one. Under `lib/src/`:

| Layer | Folders | What goes there | Which of our code it may import |
| --- | --- | --- | --- |
| Domain | `domain/`, `features/<name>/domain/` | The rules: values, calculations, and the contracts they need from outside. Plain Dart. | The domain, and files in `core/` that are plain Dart too |
| Core | `core/`, `config/` | What everything stands on and no feature owns: `Money`, the clock, the network client, build settings. | The domain and core |
| Data | `data/`, `features/<name>/data/` | Storing and fetching: the drift database, repositories, sync, HTTP clients, platform channels. | The domain, core and data |
| Application | `features/<name>/application/` | What the app does: Riverpod providers and controllers that join repositories to the domain, hand a screen what it shows and carry out what the person asked. | The domain, core, data and application |
| Presentation | `features/<name>/presentation/`, `shared/`, `theme/`, `routing/` | Screens, sheets and widgets. | The domain, core, application and presentation |

`lib/main.dart` and `lib/src/app.dart` wire these together and may import anything. Besides the table:

- **The domain is plain Dart.** No Flutter, Riverpod, drift, plugin or `dart:io`; only the packages named in `tool/layers.dart` (`domainPackages`). It gets the time, the database and the network handed to it: pass `now` in, and say what else it needs as an abstract class that `data/` implements (as `AskDataSource` and `CategoriserRuntime` do).
- **Queries are written in `data/`.** Nothing else imports `drift` or `sqlite3`.
- **Screens go through `application/`.** A screen reads its state from a provider there and sends what the person did to a controller or function there. It imports nothing from `data/`: not a repository or its provider, not the database or its rows, not another feature's client. Why not let a screen read a repository's provider: the rules that go with a write (what to post to the journal, which currency, what to refresh) then live once and not in each widget, a screen is not tied to how a row is stored, and a widget test swaps one provider for plain values with no database. It is the split in Flutter's own [architecture guide](https://docs.flutter.dev/app-architecture/guide) too: views talk to view models (here, `application/`), and view models to repositories. Where there is nothing to add, the provider or function in `application/` is two lines, and that is fine: it names what the screen shows or what the person did.
- **Only presentation builds widgets.** `application/` and `data/` import no Flutter widget library, `material_ui`, `cupertino_ui` or `go_router`.
- **Code outside `features/` imports no feature.** It is common to all of them. `routing/` is the exception: naming every feature's screens is its job.

Where a new file goes:

- A calculation, a rule or a value with no Flutter in it: `domain/<area>/`, or `features/<name>/domain/` when one feature alone uses it.
- A query, an HTTP call or a platform channel: `data/repositories/` for the database, `features/<name>/data/` for a client or device service one feature owns.
- A provider or controller: `features/<name>/application/`.
- A screen, sheet or widget: `features/<name>/presentation/`. A widget several features use: `shared/`.
- Under `features/<name>/` there are only those four folders.

Two checks in `tool/check` hold this. Both read `lib/` as text and take about a second.

**Layers**: `dart tool/layers.dart` reads every import against the rules above. A file's exports count for whoever imports it. The breaks that were there when the check began are listed in `tool/layers_baseline.txt`, and that list only gets shorter:

- A break that is not on the list fails. Fix it in the same pull request; the list takes no new lines.
- A line on the list that is no longer a break fails too, until it is taken off: `dart tool/layers.dart --prune`. When a listed file moves, change its path in the list in the same commit.
- `dart tool/layers.dart --list` prints every break by kind, with the rule each kind breaks.

The usual ways to take a line off: put the repository call in a function or controller in `application/` and call that from the screen; have the provider hand the screen a domain type or a small view model, not a database row; import `domain/enums.dart` where `app_database.dart` was imported for an enum; move a formatter that is not a widget out of `shared/` to `core/` or the domain.

**Duplication**: `dart tool/duplication.dart` finds blocks of code that appear twice: runs of 75 tokens or more, about a dozen lines, that are the same but for layout, comments and the values of strings and numbers. Generated code, localisation tables and test fixtures are not read. The number of lines inside such blocks may not go over the budget in `tool/duplication_budget.txt`. It starts a little above today's figure, for the pull requests that were already on their way when the check began.

- `dart tool/duplication.dart --clusters` lists the repeats, the biggest saving first (add `test` to see the tests', or `--min-tokens 50` for shorter ones; these only report).
- After removing a repeat, lower the budget to the new figure: `dart tool/duplication.dart --lower`. If another pull request lowered it first, update from `dev` and run it again.
- To let it go up, say why in the pull request and change the number by hand.

## Principles

How DRY, KISS and SOLID read in this code. When they pull apart, the simpler code wins.

**One home for each rule (DRY)**

- A figure is worked out once, in the domain, and every screen that shows it calls that: "money in" is `LedgerTotals.moneyInMinor` wherever it appears.
- Before writing a tile, row, sheet or dialog, look in `shared/`. Before formatting an amount or a date, look in `core/money/` and `domain/time/`.
- Two copies are not yet a pattern. Leave the second; give the third a home.
- Code that looks alike but changes for different reasons is not a repeat. Two screens that share a layout today stay two screens; do not bend them into one widget with flags.

**The simplest thing that works (KISS)**

- No layer, interface, provider or parameter until something needs it. An interface with one implementation earns its place when the domain has to call out to `data/`, or a test needs a fake; not before.
- A function before a class, a `Provider` before a `Notifier`, a value passed in before a provider looked up.
- Delete what nothing calls. Git remembers it.
- If the name needs an "and", or the doc comment needs a paragraph, it is doing too much.

**One job each, pointing inwards (SOLID)**

- *One reason to change.* A widget draws; it does not query, convert currency or decide what a transaction means. A repository stores and fetches; it does not format. A `build` that runs past about 80 lines wants to be several widgets, and a file past about 500 lines wants a second look.
- *Add without editing.* A new kind of account or transaction is an enum value and its arms in each `switch`, which the compiler then checks; not another `if` in five files.
- *Stand-ins keep the promise.* A fake or a second implementation fails and returns nothing in the same ways the contract's comments say.
- *Ask for little.* Code that needs the base currency takes the currency, not the controller that holds every currency setting.
- *Depend inwards.* The table above. Outer layers know inner ones, never the other way.

**Notification images**

- A notification's large icon or big picture goes through `notificationBitmap` (`features/reminders/data/notification_bitmap.dart`), which shrinks it in Dart first; never a file path or drawable, since Android would decode it at full size.

## Commits and pull requests

- Small, focused pull requests against `dev`, with a short description of what changed and why. `main` takes only `dev` and release pull requests (see [Branches and releases](README.md#branches-and-releases)).
- Every commit follows [Conventional Commits](https://www.conventionalcommits.org): `feat: add payee table`, `fix: …`, `feat!: …` for a breaking change. Pull requests into `dev` are rebase-merged, so each commit lands on `dev` as is and the commits set the next version and the changelog (the pre-push hook checks each title; it also accepts git's own `Revert "…"` titles and skips merge commits).
- Changes users can see are `feat` or `fix`; a privacy policy text change, for example, is a `fix` and releases as a patch. Review follow-ups they don't see use a hidden type (`refactor`, `test`, `style`, `chore`, `docs`, `ci`, `build`) so the changelog stays clean. Write them as new commits: pushed history is never rewritten, so no `fixup!`, `squash!` or `amend!` commits.
- One logical change per commit.
- Link the issue the change addresses. UI changes should include screenshots in light and dark mode; `tool/check --ui` saves both in `build/maestro/`.
- `tool/check` must pass before review; the pre-push hook runs it.
