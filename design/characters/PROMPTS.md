# Idiomatic characters: Gemini prompts (v3, hand-sculpted clay)

**Art direction:** small hand-sculpted polymer-clay figurines, photographed like product shots, in our five colours, one character per job. They are original designs, with no bricks or studs, and they avoid words that pull an image model toward a known studio or character.

**History:**
- v1, a block-built owl, read as a real brick toy.
- v2 was checked by an IP-resemblance review. That review flagged "stop-motion", "plasticine", the robot, the fox's magnifying glass and the bear's wording, so v3 changes them.

## How to make them

1. Make **`pip-hello.png` first**, with no attachment.
2. For every other prompt, attach `pip-hello.png`. For `atlas-download.png`, attach `atlas-translate.png` too.
3. Ask for a square image, 1024 × 1024 or larger. Save each one as PNG in `Idiomatic/design/characters/` with the exact file name.
4. Regenerate the image if it shows any of these:
   - bricks or studs;
   - text, letters or symbols;
   - a big-nosed, wide-mouthed "claymation" face;
   - a blue, spiky or sneakered hedgehog;
   - an apron or bonnet;
   - a background gradient;
   - extra limbs.
5. Before using a final image, run a reverse-image search on it (Google Lens or TinEye), especially for Dot, Beck and Atlas.

## Prompts

**1. `pip-hello.png`** is Pip, the mascot (hedgehog). Run it first, with no attachment.
```text
An original hand-sculpted polymer clay figurine of a small round hedgehog with a caramel-brown body, a cream face and tummy, and short soft rounded clay spines, wearing a chunky mint-green (#3BB07A) clay scarf and holding a stubby yellow clay pencil in one paw, the other paw relaxed at its side. An original design with its own distinct silhouette. Slightly uneven surfaces with subtle fingerprints, matte finish, small dark dot eyes, a small closed smile, simple rounded shapes, photographed like a product shot with soft studio lighting from the upper left and a soft contact shadow, centred, full body, generous empty space around it, flat uniform background colour #F7F2E8 with no gradient, no vignette and no floor line. No text, no letters, no logos, no bricks, no studs, no clothing other than the scarf.
```

**2. `pip-reading.png`** (attach `pip-hello.png`)
```text
Same character, clay material, lighting and background as the attached image. The same caramel-brown clay hedgehog with the mint-green scarf, sitting and reading a small open clay book whose cream pages are completely blank, with no marks, eyes looking down at the page, calm and focused. Small dark dot eyes, small closed smile, flat uniform background #F7F2E8 with no gradient, soft contact shadow, centred, full body. No text, no letters, no symbols, no logos, no bricks, no studs.
```

**3. `pip-celebrate.png`** (attach `pip-hello.png`)
```text
Same character, clay material, lighting and background as the attached image. The same caramel-brown clay hedgehog with the mint-green scarf, jumping with both paws raised in joy, a few small round clay confetti pieces in red-orange, blue, yellow and purple floating around it. Small dark dot eyes, small open happy mouth with no teeth, flat uniform background #F7F2E8 with no gradient, soft contact shadow, centred, full body, exactly two arms and two legs. No text, no logos, no bricks, no studs.
```

**4. `pip-sleep.png`** (attach `pip-hello.png`)
```text
Same character, clay material, lighting and background as the attached image. The same caramel-brown clay hedgehog curled up asleep in a cosy round ball, the mint-green scarf tucked around it, eyes closed as two small curved clay lines, a small plain soft blue clay cloud floating above it; the cloud has no face. Flat uniform background #F7F2E8 with no gradient, soft contact shadow, centred. No text, no letters, no symbols, no logos, no bricks, no studs.
```

**5. `dot-spelling.png`** is Dot, spelling (fox). Attach `pip-hello.png`.
```text
Same clay material, lighting and background as the attached image, but a new character that does not reuse Pip's scarf, spines or colours: a small fox figurine in red-orange (#E8552B) and cream polymer clay, with a rounded body, short pointed ears and a plump tail with a cream tip, holding a small pink rectangular clay eraser with both paws, as if about to rub out a mistake. An original design with its own distinct silhouette. Small dark dot eyes, a small closed smile, simple rounded shapes, flat uniform background #F7F2E8 with no gradient, soft contact shadow, centred, full body. No text, no logos, no clothing, no bricks, no studs.
```

**6. `beck-grammar.png`** is Beck, grammar (beaver). Attach `pip-hello.png`.
```text
Same clay material, lighting and background as the attached image, but a new character that does not reuse Pip's scarf, spines or colours: a small beaver figurine in blue (#2E6BE6) polymer clay with a light-grey tummy and a flat rounded tail, two small cream front teeth, holding a short straight yellow clay ruler upright like a walking stick, standing proudly. An original design with its own distinct silhouette. Small dark dot eyes, simple rounded shapes, flat uniform background #F7F2E8 with no gradient, soft contact shadow, centred, full body. No markings or numbers on the ruler, no text, no logos, no clothing, no bricks, no studs.
```

**7. `plum-style.png`** is Plum, style and rewrites (snail). Attach `pip-hello.png`.
```text
Same clay material, lighting and background as the attached image, but a new character that does not reuse Pip's scarf, spines or colours: a small round-eyed snail figurine with a soft purple (#7D52D9) polymer clay body, two small dark dot eyes set on its head rather than on stalks, and a smooth lavender shell rolled into a simple spiral, holding a small paintbrush with a yellow tip, with a short painted purple swoosh in the air behind it. An original design with its own distinct silhouette. Small closed smile, simple rounded shapes, flat uniform background #F7F2E8 with no gradient, soft contact shadow, centred, full body. No text, no logos, no bricks, no studs.
```

**8. `atlas-translate.png`** is Atlas, translation (turtle). Attach `pip-hello.png`.
```text
Same clay material, lighting and background as the attached image, but a new character that does not reuse Pip's scarf, spines or colours: a small turtle figurine with a teal-green polymer clay body and a golden-yellow (#F5B700) shell with a pattern of rounded dimples, carrying a small round globe of blue and green clay on its shell; above it float two small rounded speech-bubble shapes, one white and one blue, that contain nothing, with no marks and no symbols. An original design with its own distinct silhouette. Small dark dot eyes, a small closed smile, simple rounded shapes, flat uniform background #F7F2E8 with no gradient, soft contact shadow, centred, full body. No text, no letters, no map outlines, no logos, no bricks, no studs.
```

**9. `atlas-download.png`** (attach `atlas-translate.png` and `pip-hello.png`)
```text
Same character, clay material, lighting and background as the attached turtle image. The same golden-shelled teal clay turtle walking forward with determination, carrying a small plain white clay parcel tied with a red clay ribbon on its shell instead of the globe. Small dark dot eyes, flat uniform background #F7F2E8 with no gradient, soft contact shadow, centred, full body. No text, no letters, no labels on the parcel, no logos, no bricks, no studs.
```

**10. `keeper-privacy.png`** is Keeper, privacy (bear). Attach `pip-hello.png`.
```text
Same clay material, lighting and background as the attached image, but a new character that does not reuse Pip's scarf, spines or colours: a small bear figurine in deep-teal (#1F6F6B) and cream polymer clay, with round ears and a rounded body, holding a large golden-yellow clay padlock against its chest. An original design with its own distinct silhouette. Small dark dot eyes, a small closed smile, no clothing, no symbols on its tummy, simple rounded shapes, flat uniform background #F7F2E8 with no gradient, soft contact shadow, centred, full body. No text, no logos, no bricks, no studs.
```

## Where they appear

| Character | Places |
|---|---|
| Pip (hedgehog) | onboarding, menu bar popover header, "all clear", paused |
| Dot (fox, spelling), Beck (beaver, grammar), Plum (snail, style) | help and empty states for their kind of issue. Issue chips stay flat colour. |
| Atlas (turtle) | translation screens and model downloads |
| Keeper (bear) | privacy screen, keyboard setup |

## Provenance

These are AI-generated with Gemini from our own prompts. Record that in the repo's credits.

- AI-generated images may have weak or no copyright protection. If that matters for the project, ask a lawyer.
- Check the Gemini terms for your account.
- Reverse-image-search the final set before release.
