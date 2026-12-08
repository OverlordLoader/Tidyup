# Tidy Up remaining acceptance — December 7, 2026

## Preserved design limitations

- LevelGenerator's requested reverse-shuffle count is an attempt target, not the
  achieved difficulty. Color count and spare tubes drive the shipped ramp.
  Existing seeded boards and generous star thresholds are preserved. Muse's
  Python/BFS findings are reference evidence, not native/device timings.
- An unused resetAll API is not a player-facing defect; no destructive reset UI
  is introduced by this pass.

## External release gates

- Production rewarded/interstitial IDs remain placeholders; Info.plist retains
  Google's sample AdMob app ID. `python scripts/check-release-config.py` must
  reject this configuration before signing. Debug ads and no-ad UI test mode are
  separate from production configuration.
- Live App Store Connect product readiness has not been inspected. Do not state
  that products are absent based on README or another agent's old notes.
- GitHub environment `app-store-release-tidyup` exists and exposes the four
  required signing-secret names. Presence is not proof that credentials/profile
  are valid; no secret values were read and no signing/upload was attempted.
- Privacy declarations require the final archive/SDK report and actual behavior
  review. No ATT/consent or App Store privacy claim is certified by these tests.
- StoreKit sandbox purchase/cancel/pending/restore/refund, Google rewarded and
  interstitial callbacks, physical-device latency/audio/haptics/VoiceOver and
  installed-device icon acceptance remain separate from native source tests.
- Muse confirmed no installed Tidy Up app exists on its available Mac. The old
  Catalyst prerelease is not current-source visual or gameplay evidence.

## Persistence boundaries

- Booster counts and delivered transaction IDs are atomically replaced in a
  single local file before acknowledging StoreKit. This is device-local data,
  not an account-bound server purchase ledger or cross-device consumable restore.
- Board and undo history persist separately from inventory. Abrupt power loss
  between the inventory debit and run save is not an atomic cross-file
  transaction; physical interruption testing remains required.
- Invalid unfinished saves are retained under recovery keys with a visible
  player notice. The app never repairs a corrupt purchase ledger by resetting
  the paid balance.
- Legacy builds did not store delivered transaction IDs. On the first upgrade,
  an unfinished legacy transaction may already be reflected in the old integer
  booster balance. Its delivery cannot be reconstructed from that balance:
  suppressing it could withhold a paid purchase, while replaying it may duplicate
  a legacy grant. The new ledger prevents repeats after first recorded delivery;
  it does not retroactively prove exactly-once delivery by older versions.
