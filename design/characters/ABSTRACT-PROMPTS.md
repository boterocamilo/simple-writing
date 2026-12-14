# Abstract shape crew: Gemini prompts (to compare with the hand-drawn vector version)

The canvas page **Abstract (v3)** has the cast drawn as vector shapes. These prompts ask Gemini for the same cast, so you can compare the two. Run them with no attachment, and save the results in `Idiomatic/design/characters/explore/`.

## 1. `abstract-pip.png`: the mascot alone
```text
A minimal flat vector mascot made from simple geometric shapes: a fox represented as one rounded square in warm orange (#E8662B) with two small rounded triangle ears on top, a cream (#FFF4E0) oval muzzle at the bottom with a small dark oval nose, two dark dot eyes, and a mint-green (#3BB07A) rounded bar as a scarf across the bottom edge. No arms, no legs, no tail, no outlines, solid flat colour fills only, no gradients, no textures, no shading, no drop shadow, crisp edges like a modern app icon character. Centred with generous empty space around it, flat uniform background colour #F7F2E8. No text, no letters, no logos.
```

## 2. `abstract-crew.png`: the whole cast in a row
```text
A row of six minimal flat vector characters made from simple geometric shapes, evenly spaced on one line, each the same height, all with two small dark dot eyes and no arms or legs. From left to right: (1) a fox as one rounded square in warm orange (#E8662B) with two rounded triangle ears, a cream oval muzzle and a mint-green bar scarf; (2) a red-orange (#E8552B) circle with a tiny smile; (3) two stacked rounded rectangles in blue (#2E6BE6 on top, darker #1E4FB8 below), the top one shifted slightly right, with white-ringed eyes on the top block; (4) a thick purple (#7D52D9) wavy squiggle line with round ends and white-ringed eyes on its first hump; (5) two overlapping rounded speech bubbles, a pale yellow one behind and a sunny yellow (#F5B700) one in front with the eyes, both blank inside; (6) a deep-teal (#1F6F6B) rounded arch like a small doorway with a golden-yellow door panel and white-ringed eyes at the top. Solid flat colour fills only, no outlines except a thin darker-yellow edge on the bubbles, no gradients, no textures, no shading, no drop shadows, crisp modern app-illustration style, flat uniform background colour #F7F2E8. No text, no letters, no numbers, no labels, no logos.
```

## What to compare

- **Crispness at small sizes.** Shrink both versions to 24 px.
- **Character.** Does Gemini's version add charm, or just noise?
- **Consistency.** Do the six look like one family?
- **Practicality.** The hand-drawn version is real vector and can be animated in SwiftUI. A Gemini version would have to be traced into vector before it ships.
