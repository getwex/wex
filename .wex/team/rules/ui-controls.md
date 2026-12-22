# Building controls

Every button or control ships with all of these in its first version, not after a complaint:

- **Hover:** a soft tile behind it and a brighter mark while the pointer is on it.
- **Press:** a deeper tile while it's held.
- **Pointer:** the pointing-hand cursor.
- **Haptic:** a trackpad tap when it acts (`NSHapticFeedbackManager`).
- **State motion:** a small animation when its state flips, such as a star that swells as it turns on.
- **Keyboard:** it takes focus, shows a focus ring, and acts on Return or Space.
- **Reduce Motion:** no movement when it's on; the state still changes.
- **VoiceOver:** a label that names the action and its state ("Star", "Unstar").

Check it by feel, not only by function: take a shot while hovered and while pressed, and
compare it with the controls next to it. If the existing controls nearby lack any of this,
don't copy them: build yours right and note the others.

In Wex's Mac app, `WexPagePopup.BarButton` (`macos/Sources/Editions/Orca/Wex/WexPages.swift`)
does all of this for an AppKit button; reuse it or match it.
