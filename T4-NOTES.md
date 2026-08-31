# T4 Notes

## Target and Safety Boundary

Complete removal is exposed only for three non-essential targets:

- `Microsoft.MicrosoftSolitaireCollection`
- `Clipchamp.Clipchamp`
- `Microsoft.BingNews`

The UI enables the action from external catalog metadata, while the engine independently enforces the allowlist. A package identifier supplied outside this set is rejected before UAC is requested.

## Elevation Lifecycle

The normal Flutter process and its engine remain unelevated. `packages.remove` creates a private named pipe and starts a second copy of the engine with the Windows `runas` verb. This is the only point at which UAC appears.

The elevated instance performs one removal operation, streams progress and its final structured result over the private pipe, then exits. Declining UAC returns a `cancelled` result and starts none of the three mutation steps.

## Required Removal Steps

T5 adds a required, verified System Restore Point before these three T4 mutation steps. If that safety gate fails, none of the steps below starts. The elevated helper then executes and verifies every required T4 step independently:

1. `Get-AppxPackage -AllUsers -Name <target>` entries are removed with `Remove-AppxPackage -AllUsers`, then queried again.
2. matching online-image entries are removed with `Remove-AppxProvisionedPackage -Online -AllUsers`, then queried again. This is the step that prevents registration in newly created profiles.
3. scheduled-task actions/names and service names/display names/image paths are inspected for an exact package-identity reference. Matches are disabled, then queried again to verify their disabled state. Shared Windows Store/AppX services are never disabled.

An already-absent registration, provisioning record, or package-specific trigger is a verified success rather than an error, which makes a retry safe.

## Partial Failure Behavior

The steps are independent and continue after a failure so the utility can still deprovision a package even if one existing user registration is locked. The result includes `succeeded`, `partialFailure`, `outcome`, and a structured record for each step.

No false rollback is claimed. If one step fails after another succeeds, completed system changes remain in place, the UI identifies the exact failed step, and inventory is refreshed. Retrying is safe because each step re-enumerates current Windows state.

## VM Acceptance Test

1. Use a Windows 11 24H2-or-later VM snapshot with one supported target present.
2. Expand the target in **Package Inventory**, choose **Remove completely**, acknowledge the scope, and approve UAC.
3. Confirm all three step chips report success.
4. From an elevated PowerShell window, verify existing users and provisioning:

   ```powershell
   Get-AppxPackage -AllUsers -Name Microsoft.MicrosoftSolitaireCollection
   Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq Microsoft.MicrosoftSolitaireCollection
   ```

   Both commands must return no matching package. Substitute the chosen target when testing Clipchamp or Bing News.

5. Create a new local Windows user, sign into it once, and confirm the target does not appear. Record this sequence for the required T4 submission video.

Restore the VM snapshot between destructive test runs.
