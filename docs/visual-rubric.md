# MacAMP visual measurement rubric

Deliverable: vector-hybrid (procedural SVG/vector geometry and font text). Measurement reference: the original Winamp 2.91 pixel framework, entity by entity. A global score is not the target.

For every visual entity, capture the original and current render at matched scale and score these dimensions:

1. Colour: source/sampled colours, gradients, palette relationship to adjacent controls.
2. Alignment: face vs hit zone, inner label centre, baseline, margins, right-edge spacing, row height.
3. Font: typeface, size, advance, letter spacing, contrast, state colour.
4. Detail: is the shape overly simplified? Are bevels, emboss, fade, shadow, gradient and blend mode present where the original has them?
5. Function: normal/hover/pressed/active/disabled states, LED/tab behaviour, click/seek/drag, visibility and clipping.

Record exact original/current bounding boxes and sampled colours. Do not infer missing features from a screenshot when the implementation already has them; verify the render path before scoring function.
