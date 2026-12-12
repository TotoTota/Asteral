# Asteral brand sheet

Status: **draft for approval**. The UI rebuild follows this sheet exactly.

## Personality

Calm, capable, a little charming. Asteral should feel like a first-party Mac utility with a friendly companion living inside it, not a sci-fi dashboard. Warmth comes from color and from Nova, never from decoration.

## Name and logo

- **Wordmark:** "Asteral" in SF Pro Rounded, Semibold, ink color, normal tracking.
- **Logo mark:** Nova's silhouette (a rounded five-point star) without a face, for small sizes and monochrome use.
- **App icon:** Nova with her face, centered on a warm off-white squircle (`#F4F1EA`) with a soft lilac ground shadow. There's no gradient background, and the icon grid follows macOS (824/1024 tile).
- **Menu bar:** a monochrome template glyph of the star outline with eye cut-outs. It fills solid while the engine runs.

## Palette: Nebula (triadic pastels)

Lilac, butter and aqua sit roughly 120° apart on the color wheel at matched lightness, so none of them dominates. The pastels are only ever surfaces. Text is always a deep ink of the primary hue.

| Token | Light | Dark | Use |
|---|---|---|---|
| `canvas` | `#FBFAF7` | `#17151C` | Window background |
| `sidebar` | `#F4F1EA` | `#1F1C26` | Sidebar, inset areas, secondary buttons |
| `surface` | `#FFFFFF` | `#24212D` | Cards and panels |
| `hairline` | `#E9E3D6` | `#FFFFFF` at 8% | Borders and dividers |
| `ink` | `#3A2F5E` | `#EFEAFB` | Primary text and icons |
| `inkSecondary` | `#736C86` | `#ADA6C2` | Supporting text (4.8:1 on canvas) |
| `inkTertiary` | `#A59FB5` | `#7D7790` | Placeholders and disabled text only |
| `lilac` | `#D6C8F4` | same | Primary accent: main button, selection, Nova |
| `lilacStrong` | `#C9B8F0` | same | Hover and pressed states of lilac |
| `butter` | `#F7E7AE` | same | Busy and attention states, Nova's cheeks and sparkle |
| `aqua` | `#B9E4E8` | same | Ready and live status |
| `aquaInk` | `#1B4A50` | same | Text on aqua (7.2:1) |
| `rose` | `#F4C6CF` | same | Errors |
| `roseInk` | `#6B2737` | same | Text on rose (7.0:1) |

Rules:

- **Text on any pastel fill** is `#3A2F5E` (or the matching ink token) in both modes, at 9.7:1 on butter, 7.7:1 on lilac and 6.6:1 on lilacStrong.
- **The pastels look the same in both modes.** Only the neutrals change.
- **One lilac-filled button per screen.** Everything else uses sidebar-colored or plain buttons.
- **No gradients, glows or starfields.** Shadows appear only on popovers and the icon.

## Typography

All type uses San Francisco, the system font.

| Style | Font | Size and weight |
|---|---|---|
| Large title | SF Pro Rounded | 26, Semibold |
| Title | SF Pro Rounded | 17, Semibold |
| Body | SF Pro Text | 13, Regular |
| Label | SF Pro Text | 12, Medium |
| Caption | SF Pro Text | 11, Regular |
| Numbers (tok/s, context) | SF Pro Rounded | Semibold, with monospaced digits |
| Endpoints, code, logs | SF Mono | 12 |

- Copy is in sentence case everywhere, uses no exclamation marks, and names actions verb-first ("Start engine", "Copy URL").

## Layout

- **Window structure:** a native split view. The sidebar lists Overview, Chat, Launch and Settings, with Nova (28 pt) and her status line in the sidebar footer.
- **Toolbar:** the engine's Start/Stop button and the Low/Medium/XHigh effort control.
- **Spacing:** an 8 pt grid; cards have a 12 pt corner radius, 1 px hairline borders and 20 pt padding.
- **Controls:** standard macOS controls (toggles, sliders, segmented controls), tinted with lilac and ink.

## Nova, the companion

**Anatomy:**
- **Body:** a lilac five-point star with fully rounded points.
- **Face:** two ink oval eyes and a small rounded mouth.
- **Details:** butter cheeks and a tiny butter sparkle above the face.

**Sizes:**
- 120 pt on Overview, as the hero.
- 28 pt in the sidebar footer and chat avatar.
- 16 pt as the menu bar glyph, monochrome.

**States** (driven by real engine events):

| Engine | Nova | Motion | Status line |
|---|---|---|---|
| Off | Asleep, eyes closed, a "z" drifts up | Slow breathing, 4 s | "Napping" |
| Downloading | Holds a small bundle; a progress ring circles her | Gentle sway | "Fetching the model · 42%" |
| Verifying / loading | Stretches, eyes open slowly | Rise and settle, 1.5 s | "Waking up…" |
| Ready | Awake, blinks every ~4 s | Idle bob, 2.6 s | "Ready" |
| Thinking (reasoning tokens) | Looks up; three dots pulse | Still body | "Thinking…" |
| Answering (content tokens) | Talks; bob speeds up with tok/s | 0.9 s at 60+ tok/s | "Answering · 64 tok/s" |
| Compacting | Squish-and-stretch while she tidies | 1.2 s | "Tidying the context…" |
| Error | Dizzy swirl eyes, slight tilt | One wobble, then still | "Something went wrong" |

**Effort expressions:**
- **Low:** relaxed, half-lidded eyes.
- **Medium:** neutral.
- **XHigh:** focused brows and slightly larger eyes.

Nova also does a quick hop whenever you change the effort level.

**Rules:**
- Nova never covers content or blocks a click.
- With Reduce Motion on, she holds a still pose per state.
- Settings → Appearance → "Show Nova" hides her entirely; the status line remains.
