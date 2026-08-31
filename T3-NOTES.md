# T3 - Package Inventory Notes

## Requirement Mapping

| Document requirement | Implementation |
| --- | --- |
| Enumerate installed AppX/MSIX packages | `packages.list` invokes `Get-AppxPackage` in the headless .NET engine. |
| Distinguish per-user, provisioned, and both | Current-user and unelevated provisioned-store results are merged by package identity name into `perUser`, `provisioned`, or `both`. |
| Icon, recognizable name, description, status, expandable detail | Each Flutter `ExpansionTile` has a semantic icon, catalog display name, one-line description, scope chip, and details grid. |
| Hide identifiers from the primary list | Package key, full name, family name, publisher, version, and location appear only after expansion. |
| External metadata with at least ten records | `flutter_ui/assets/package_catalog.json` contains 16 records and is governed by `shared/schemas/package-catalog.schema.json`. |

## Inventory Approach

The Apps section requests `packages.list` from the engine and renders a data-driven, virtualized list in Flutter.

## Data Schema

Flutter loads `assets/package_catalog.json` for the user-facing display name, semantic icon key, and one-line description. There are no package-specific name or description conditionals in Dart. Unmatched packages receive only generic presentation fallbacks; identifiers remain in the expanded details.

The formal schema is `shared/schemas/package-catalog.schema.json`. The catalog is an array with a minimum of ten entries. Every entry requires:

- `match`: case-insensitive package name/key/family prefix
- `displayName`: recognizable primary-row name
- `description`: one-line description
- `icon`: presentation-layer semantic icon key
- `completeRemovalSupported`: optional T4 capability flag, defaulting to false

The engine returns identity and scope fields separately: `packageKey`, `name`, `packageFullName`, `packageFamilyName`, `publisher`, `version`, `installLocation`, `installedForCurrentUser`, `provisioned`, `scope`, and `provisionedSource`.

## Scope Resolution

Packages installed for the invoking Windows user are queried directly by the normal unelevated engine.

Provisioned scope is also read unelevated, as required by Architecture Section 2.3. The engine first invokes `Get-AppxProvisionedPackage -Online`. Some standard-user environments return an empty result without an error; in that case the engine reads the machine-readable `AppxAllUserStore\Applications` registry view and excludes families recorded under `Deprovisioned`. Both sources are read-only. The response exposes `provisionedSource` as `onlineImage`, `registry`, or `unavailable`, so the UI never presents an unverified zero result as authoritative.

If both sources are unavailable, current-user packages remain visible, `provisionedAvailable` is false, and the UI explicitly states that system-image scope is incomplete. T3 never triggers UAC; elevation remains reserved for the T4 removal mutation.

## UI Treatment

The collapsed row presents icon, recognizable display name, one-line description, and a scope/status chip. Technical identifiers appear only after expansion. The list uses `ListView.separated`, so Flutter builds visible rows rather than the whole inventory at once.

## Verification Gate

On a Windows 11 VM, open Package Inventory and verify:

1. No UAC prompt appears and the Engine remains unelevated.
2. The provisioned-scope warning is absent and Scope source is not `Unavailable`.
3. At least one stock image package reports `Provisioned` or `Both` when such a package exists.
4. Expanding a row reveals identifiers that are absent from its collapsed primary row.
5. Refreshing reruns the unelevated scope query rather than displaying stale scope.
