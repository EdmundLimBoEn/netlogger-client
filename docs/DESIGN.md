# Design notes

Working display name: **Netlogger Client**, always marked unofficial. Do not copy NetLogger's or NetLogger Companion's name, artwork, icon or screens.

## Look

- Near-black background (around #0B0C0E to #111214), slightly lighter surfaces only where a surface is needed. No nested cards.
- One quiet accent colour, a muted blue or desaturated teal. No neon, no red, no orange. Errors and warnings use neutral tones plus text and icons, not red.
- Generous spacing, elegant type. Web: a system or well-chosen sans with tabular numerals for frequencies and times. iOS: native San Francisco, native navigation, lists and toolbars so it feels close to iOS 26/27.
- Desktop web uses the width: for example a net list on the left and the selected live net on the right, or a wide table-like list with aligned columns. Do not stretch a phone layout across a desktop. Phone web is a single column with comfortable tap targets.
- No placeholder boxes, no decorative gradients or glows, no emoji icons, no uppercase eyebrow labels, no pulsing "live" dots, no arrows on buttons.
- The current station in a check-in list is clearly marked with the accent (for example an accent bar and label "Now"), readable without relying on colour alone.

## Copy

All user-facing text is placeholder copy written to be readable. Record every string in `docs/NEW-STRINGS.md` with its location. Never put raw token keys in the UI.
