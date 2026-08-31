# T5 Notes

## Hard Safety Gate

Complete package removal now begins with a required System Restore Point in the same elevated helper transaction. The AppX removal, image deprovisioning, and reinstall-trigger steps are not invoked unless Windows reports success and the engine can find a new restore-point sequence number with the exact operation description.

If creation or verification fails, the result is `outcome: "blocked"`, `removalStarted: false`, and contains only the failed restore-point step. The UI states that no package changes were made and gives recovery guidance instead of offering a warning-and-continue path.

## Fresh Point and Windows Frequency Limit

Windows normally suppresses additional restore points for 24 hours. Immediately around the creation request, the helper sets the documented `SystemRestorePointCreationFrequency` value to `0`. It preserves and restores the previous value, or removes the temporary value if none existed. This guarantees that an earlier restore point is not mistaken for the point required by the current removal.

The description has this form:

```text
Windows Utility - before removing Clipchamp.Clipchamp
```

The engine records and displays the verified sequence number.

## Honest Progress

The UI presents four stages:

1. Create and verify a fresh System Restore Point.
2. Remove registrations for existing users.
3. Deprovision the package from the Windows image.
4. Disable package-specific reinstall triggers.

While Windows creates the restore point, the elevated helper sends an update every five seconds. The interface shows the current stage and elapsed time. Because Windows does not expose a reliable percentage for restore-point creation, the UI does not invent one.

Restore-point creation has an eight-minute bound. A timeout blocks removal and identifies System Protection, free disk space, and Volume Shadow Copy as the places to investigate.

## Failure Guidance

Failures are classified where Windows provides enough information:

- `SYSTEM_PROTECTION_DISABLED`: turn on System Protection for the Windows drive and allocate restore-point storage.
- `VSS_UNAVAILABLE`: confirm Volume Shadow Copy can run and that the drive has free space.
- `RESTORE_POINT_ACCESS_DENIED`: approve elevation and check local System Restore policy.
- `RESTORE_POINT_NOT_VERIFIED`: Windows returned but no fresh matching sequence could be verified.
- `RESTORE_POINT_TIMEOUT`: Windows did not complete within eight minutes.
- `RESTORE_POINT_FAILED`: an unclassified restore-point failure.

## VM Acceptance Test: Blocking Path

Use a VM snapshot with a supported package present.

1. In the VM, run `SystemPropertiesProtection`.
2. Select the Windows drive, choose **Configure**, select **Disable system protection**, and apply the change.
3. Start Windows Utility unelevated and request complete removal.
4. Approve UAC.
5. Confirm the UI reports **Removal blocked—no package changes made** and explains how to enable protection.
6. Verify the target is still installed:

   ```powershell
   Get-AppxPackage -AllUsers -Name "Clipchamp.Clipchamp"
   ```

   This command must still return the package.

## VM Acceptance Test: Successful Path

1. Run `SystemPropertiesProtection` again.
2. Select the Windows drive, choose **Configure**, turn on System Protection, allocate disk space, and apply.
3. Retry removal and confirm all four stages succeed.
4. From Administrator PowerShell, verify the newest restore point:

   ```powershell
   Get-ComputerRestorePoint |
     Sort-Object SequenceNumber -Descending |
     Select-Object -First 1 SequenceNumber, Description, CreationTime
   ```

5. Confirm the description names Windows Utility and the removed package.
6. Repeat the T4 existing-user, provisioning, and new-profile checks.

Record both the disabled-protection blocking path and the successful path for submission evidence.
