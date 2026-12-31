# MacAMP visual measurement rubric

Deliverable: vector-hybrid. Measurement reference: original Winamp 2.91 pixels, entity by entity.

For each entity, compare original and current at matched scale for:
1. Colour and gradients.
2. Alignment: face/hit zone, ink centre, baseline, margins and row height.
3. Font: face, size, advance and state colour.
4. Detail: bevel, emboss, fade, shadow, gradient and blend mode.
5. Function: normal/active/disabled states, LEDs, click/drag and clipping.

Record exact original/current bounding boxes and sampled colours. Verify the render path before calling a feature missing.

## Binding typography and layout rules
- Button text uses **6 pt** everywhere; small non-button secondary labels use **5 pt** or a consistent reference label size.
- Labels are centred by **measured ink bounds** or native `button_box` with `Center` alignment and zero padding.
- Label bounds must be centred horizontally and vertically inside the button face, and clear of LEDs or indicators.
- Sequential layout uses `v.col`/`v.row` flow. `v.stack` is only for background-plus-overlay composition; never put a full-panel image inside the flow column.
- Never draw row backgrounds taller than the row. Use vector row styles or exact vector rects — no canvas pixel painting of labels or playlist rows.
- Button hit zones must match vector button faces in both position and size.
- Playlist chrome, buttons, time boxes and labels are **fully procedural native UI** (`Style.gradient`, `button_box`, styled `v.row`/`v.col`, vector `ui.Font` text and symbol glyphs). No SVG-uploaded texture or `v.image` is permitted on that panel: texture resampling at non-integer backing scale blurs both text and button faces.
- Use native `button_box` for black bordered time/readout boxes because `text_box` does not paint `bg`/`border` in Blood v0.0.25.
