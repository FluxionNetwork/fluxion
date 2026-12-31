---
name:  Bug Report
about: Something is broken?
---

<!--
Note: Issues that don't follow the template may be closed. Filling it out
completely helps us reproduce and fix the problem faster.

All text inside <!-- --> is a hint for you and is hidden once posted.
-->

### Bug Report

#### Summary
<!-- A clear, one-paragraph description of the problem. -->

#### Current behaviour
<!-- What actually happens? If it hangs or crashes, say exactly where
     (which attack, which menu step, and the last message shown). -->

#### How to reproduce
<!-- Step-by-step. Include the attack you chose (Handshake Snooper /
     Captive Portal), and whether anything was selected when it failed. -->
1.
2.
3.

#### Expected behaviour
<!-- What should have happened instead? -->

#### How you ran Fluxion
- Mode: <!-- interactive menu / auto (-a) -->
- Display: <!-- xterm (default) / tmux (-m) / headless -->
- Command line: <!-- e.g. sudo ./fluxion.sh -d -->

#### Debug log (for hangs or crashes)
<!-- Re-run with debug enabled and paste the last ~30 lines, including the
     point where it stops. -->
```
sudo ./fluxion.sh -d
```

#### Specs
<!-- Run the diagnostics script as root and paste the full output. It
     collects your Fluxion version/commit, OS, adapter, driver, chipset,
     monitor/AP-mode and injection support, and more. -->
```
sudo bash scripts/diagnostics.sh [interface]
```

<!-- Privacy: if you paste any scan output, mask the BSSIDs/SSIDs of
     networks that aren't yours. -->
