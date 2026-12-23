import Foundation

/// The built-in Design skills: practical rules for the design agent, seeded like the other built-in skills
/// (data/code/cowork/skills/<name>/SKILL.md, user edits kept). Pick one from the Design composer's "+" menu or
/// type `/name what to make`; the skill's text then comes with that request (AgentSession.skillRequest).
enum DesignSkills {
    static var names: [String] { builtIns.map(\.name) + [MotionSkill.name] }

    static let builtIns: [(name: String, description: String, body: String)] = [
        ("interactive-prototype", "Asteral Design: a clickable, realistic app or product prototype with real screens, states and navigation.", prototype),
        ("make-a-deck", "Asteral Design: a slide deck (16:9 HTML slides) with a clear story, one idea per slide and optional speaker notes.", deck),
        ("make-tweakable", "Asteral Design: add live Tweaks controls (tweaks.json) for a design's key parameters: colors, sizes, spacing, layout.", tweakable),
        ("frontend-design", "Good taste for UI and web design when there is no design system: type, color, spacing, layout and polish rules.", frontend),
        ("wireframe", "Asteral Design: a grayscale, low-fidelity wireframe to explore structure, hierarchy and flow before visual design.", wireframe),
        ("make-a-doc", "Asteral Design: a printable document or one-pager (A4 HTML pages): briefs, reports, case studies, resumes.", doc),
    ]

    static let prototype = #"""
    # Interactive prototype

    Build a prototype that feels like the real product: real screens, real data, and every visible control does
    something. One `index.html`, `styles.css` and `script.js`, no frameworks, no network.

    ## Before you write
    1. Name the product, the user and the one task the prototype must show (sign up, book, check out, review...).
    2. List the screens (3-6) and how you move between them. Write it as a todo list with todo_write.
    3. Pick the main screen. Build it first and well; the others reuse its layout and components.

    ## Structure
    - One `<section class="screen" id="...">` per screen inside `<main>`. Only one is visible at a time:
      `.screen { display: none } .screen.is-active { display: block }`.
    - A small router in script.js: `function show(id) { ... }` that swaps `is-active`, updates the nav state and
      scrolls to the top. Links use `data-go="screen-id"`; one click handler on `document` reads it.
    - Keep app state in one plain object (`const state = { cart: [], user: null }`) and one `render()` function
      that updates the parts of the page that depend on it. Never keep state in the DOM only.
    - Modals and sheets: a `<dialog>` element with `showModal()` and `close()`; Escape closes it.

    ## Make it feel real
    - Realistic content: names, prices, dates, counts, avatars as initials in colored circles. No lorem ipsum,
      no "Item 1", no "John Doe".
    - States: hover, focus-visible, active and disabled for every control; an empty state, a loading state
      (a short `setTimeout` with a skeleton) and an error state where they matter.
    - Forms validate on submit: show a message under the field, keep what the user typed, focus the first error.
    - Feedback after actions: a toast that disappears after 3 seconds, a count that changes, a row that appears.
    - Transitions: 150-250 ms on opacity and transform only. Respect `prefers-reduced-motion`.

    ## Layout
    - Design at 1440 wide; it must still work at 390 wide (stack columns, collapse the nav into a menu button).
    - App shells: a 240-280 px sidebar or a 56-64 px top bar, content max width 1200 px, 24-32 px gutters.
    - Use the design system's tokens (`var(--color-...)`, `var(--space-...)`, `var(--radius-...)`) for every value.

    ## Built-in AI (only when the user wants AI behaviour)
    - `await asteral.complete("prompt")` returns a string from the local model; it takes a few seconds.
    - Always show a loading state, catch errors and show a friendly message, keep prompts short.

    ## Checklist before you answer
    - [ ] Every button and link does something (navigates, opens, changes state) or is clearly disabled.
    - [ ] The first screen makes sense on its own; the nav shows where you are.
    - [ ] No console errors (inspect_design reports them).
    - [ ] Works at 390 wide: nothing overflows sideways.
    - [ ] Reply in 2-4 sentences: the flow you built and what to click first. No code in the chat.
    """#

    static let deck = #"""
    # Make a deck

    A deck is a story, not a document. Decide the story first, then design slides that each make one point.

    ## Plan (write it as a todo list)
    1. Audience and goal: who watches, and what they should think or do at the end.
    2. The storyline in 6-12 slide titles. Each title is a full sentence that states the point
       ("Local models now match cloud quality for code"), not a topic ("Quality").
    3. Pick 2-3 slide layouts and reuse them: title, statement, content with visual, big number, comparison.

    ## Format (Asteral slides)
    - Each slide is `<section class="slide">` directly inside `<body>`, in order. Slides are 1920x1080; use px.
    - Nothing may overflow a slide. Lay out inside with flex or grid; a fixed safe margin of 96-140 px.
    - Title position and size are the same on every content slide. Body text at least 28 px, titles 56-96 px,
      big numbers 160-280 px.
    - At most 6 short lines or 3 bullets per slide. Split a slide that needs more.
    - Include a title slide, section dividers for decks over 8 slides, and a closing slide with the ask or summary.

    ## Visual rules
    - One focal point per slide: the number, the image, the chart or the sentence. Everything else is quieter.
    - Use the design system's colors: one accent for emphasis, never more than three colors on a slide.
    - Charts: draw them in SVG or CSS (bars and lines), label values directly, no legends when labels fit,
      no 3D, no gridlines heavier than a hairline.
    - Images: real ones from assets/ or generated ones; otherwise a tasteful shape or color field, never a broken image.
    - Alternate dense and light slides so the deck breathes. A full-bleed statement slide every few slides helps.

    ## Speaker notes (when the user or the project asks for them)
    - Put the notes for each slide in `<aside class="notes">...</aside>` as the last child of that slide.
    - Hide them on the slide: add `.slide aside.notes { display: none; }` to styles.css.
    - Write what the presenter says, not what the slide shows: 2-5 short sentences, spoken style, with the
      transition to the next slide at the end. Plain text or simple `<p>` paragraphs only.
    - Every slide gets notes, including the title and closing slides.

    ## Checklist before you answer
    - [ ] Read only the titles in order: they tell the whole story.
    - [ ] Every slide passes inspect_design: no overflow, no text under 28 px, contrast is fine.
    - [ ] Titles sit at the same place on every content slide.
    - [ ] Notes are present (if asked) and hidden on the slides.
    - [ ] Reply in 2-4 sentences: the storyline and one idea for the next pass. No code in the chat.
    """#

    static let tweakable = #"""
    # Make it tweakable

    Tweaks are live controls the user moves in the canvas's Tweaks panel. You declare them in `tweaks.json`;
    each one sets a CSS custom property. Asteral writes the current values to `tweaks.css` (loaded last).
    Never edit tweaks.css yourself.

    ## 1. Choose 3-8 controls that matter
    Pick the parameters someone would actually want to try: the accent color, the display type size, the
    spacing density, the corner radius, the card count or the layout variant. Skip anything cosmetic that no one
    would change. Fewer good controls beat many weak ones.

    ## 2. Write tweaks.json
    ```json
    {"tweaks": [
      {"name": "--accent", "label": "Accent", "type": "color", "value": "#5B5BD6"},
      {"name": "--hero-size", "label": "Hero size", "type": "range", "min": 48, "max": 160, "step": 4, "unit": "px", "value": "96"},
      {"name": "--density", "label": "Density", "type": "range", "min": 0.75, "max": 1.5, "step": 0.05, "value": "1"},
      {"name": "--radius", "label": "Corner radius", "type": "range", "min": 0, "max": 32, "step": 2, "unit": "px", "value": "12"},
      {"name": "--layout", "label": "Layout", "type": "select", "options": ["grid", "list"], "value": "grid"}
    ]}
    ```
    - Types: `range` (needs min, max, step; unit is optional), `color` (hex), `select` (options are strings).
    - `name` is a CSS custom property that starts with `--`. `label` is short, sentence case.
    - `value` is always a string, and must be what the design looks like now.

    ## 3. Use every tweak in styles.css
    - Give each property a default in a `:root` rule at the top of styles.css, equal to its tweaks.json value.
    - Use it where it belongs: `font-size: var(--hero-size)`, `background: var(--accent)`,
      `border-radius: var(--radius)`, `padding: calc(var(--space-5) * var(--density))`.
    - A unitless range (like density) multiplies spacing with `calc()`.
    - Derive related values from one tweak instead of adding more tweaks:
      `color-mix(in srgb, var(--accent) 15%, white)` for a tint, `calc(var(--hero-size) * 0.4)` for a subtitle.
    - Select tweaks: branch in script.js. Read the value and set a data attribute, then style by attribute:
      ```js
      function applyLayout() {
        const v = getComputedStyle(document.documentElement).getPropertyValue('--layout').trim();
        document.body.dataset.layout = v || 'grid';
      }
      applyLayout();
      window.addEventListener('load', applyLayout);   // after tweaks.css has loaded
      new MutationObserver(applyLayout).observe(document.documentElement, { attributes: true, attributeFilter: ['style'] });   // live changes
      ```
      ```css
      body[data-layout="list"] .cards { grid-template-columns: 1fr; }
      ```

    ## 4. Check
    - Move each control mentally from min to max: nothing may overflow or break at either end. Narrow the range
      if it does.
    - Read the files back: every `--name` in tweaks.json appears in styles.css (or script.js for selects).
    - When the user asks to change a default, edit the `value` in tweaks.json and the `:root` default together.
    - Reply in one or two sentences listing the controls. No code in the chat.
    """#

    static let frontend = #"""
    # Frontend design: good taste without a design system

    Use these rules when no design system decides for you, or when the user asks for "something that looks good".
    Pick a direction, commit to it, and stay consistent.

    ## Choose a direction first (one line each)
    - Mood: calm and editorial, crisp and technical, warm and friendly, bold and graphic. Pick one.
    - Palette: one neutral family (warm or cool grays), one accent, optionally one secondary. Write them as
      custom properties in `:root` and use only those.
    - Type: one family for everything, or a display face plus a text face. Offline only: system stacks
      (`-apple-system, system-ui`), `ui-rounded`, `ui-serif` (New York), `ui-monospace`.

    ## Type
    - A scale with clear steps, e.g. 12, 14, 16, 20, 24, 32, 48, 64. Body 16 px, line-height 1.5.
    - Display text: tighter line-height (1.05-1.15) and slight negative letter-spacing (-0.01 to -0.03em).
    - Weights: 400 for text, 500-600 for labels and headings. Avoid 300 and 800+ except for one hero line.
    - Line length 45-75 characters. Sentence case. No all-caps paragraphs; small caps labels only, tracked +0.06em.

    ## Color
    - Mostly neutral: about 90% background and text, 10% accent. The accent marks the primary action and the
      current state, nothing else.
    - Text contrast at least 4.5:1; muted text still at least 4.5:1 on its background.
    - Dark text is near-black with a tint of the palette (#1C1B22), not pure #000. Backgrounds are slightly off-white.
    - No rainbow gradients, glows or neon. A subtle two-stop gradient of the same hue is the most you need.

    ## Space and layout
    - A 4 or 8 point scale: 4, 8, 12, 16, 24, 32, 48, 64, 96. Never random values like 13 or 27.
    - Related items close, groups far apart: the space between groups is at least twice the space inside them.
    - A grid: 12 columns, max content width 1120-1280 px, gutters 24-32 px. Align left edges.
    - Sections breathe: 96-160 px vertical padding on landing pages, 24-32 px inside app panels.

    ## Components
    - Buttons: 36-44 px high, 16-20 px horizontal padding, radius consistent with cards. One primary per view.
    - Cards: 1 px hairline border or a very soft shadow, not both heavy. Same radius everywhere (8-16 px).
    - Inputs: visible label above, 40 px high, clear focus ring in the accent color.
    - Icons: inline SVG, one stroke width (1.5-2 px), sized to the text next to them.
    - Tables: left-aligned text, right-aligned numbers with tabular figures, hairline row dividers, no zebra stripes.

    ## Details that make it look designed
    - Real content with specific numbers and names. Short, verb-first button labels.
    - Hover and focus states on everything clickable; 150-200 ms transitions.
    - Optical alignment: icons and text centered on the cap height; quotes hang outside the text edge.
    - One memorable element per page: a striking headline, a custom illustration, an unusual layout. Only one.
    - Restraint: remove any decoration that does not help understanding.

    ## Avoid
    - Centered text blocks longer than two lines; more than two typefaces; text over busy images without a scrim.
    - Emoji as icons, stock phrases ("Unlock your potential"), fake logos with real brand names.
    - Every element in a different color or radius.
    """#

    static let wireframe = #"""
    # Wireframe

    A wireframe settles structure, hierarchy and flow before anyone argues about colors. It must be quick to read
    and obviously not final.

    ## Look
    - Grayscale only: background #FFFFFF, panels #F4F4F5, lines #D4D4D8, text #18181B and #71717A.
      At most one accent (a single blue or the design system's accent) for the primary action.
    - One system font. Sizes: 32 for page titles, 20 for section titles, 14-16 for text, 12 for notes.
    - Boxes with a 1 px solid or 1.5 px dashed border, radius 4-8 px. No shadows, gradients or images.
    - Images and media are gray boxes with a diagonal cross (an inline SVG with two lines) and a short label
      ("Product photo", "Map"). Icons are 16-20 px circles or squares.

    ## Content
    - Real labels and representative text: real headings, button labels and a sentence or two of copy.
      Lorem ipsum hides structure problems; avoid it.
    - Show the realistic amount of content: 5 rows in a table, not 2; a long name that wraps.
    - Show the important states: empty, filled, error. Put them side by side when they matter.

    ## Structure
    - Start from the content priority: list the 3-5 things the page must show, most important first, and size
      them in that order.
    - A clear grid (12 columns at 1440 wide, 24 px gutters) and consistent spacing (8, 16, 24, 48).
    - For flows, put screens side by side in a row (each 390 or 1280 wide in a frame with a title above),
      with small arrows or numbered steps between them.

    ## Annotations
    - Numbered notes: a small dark circle with a number next to the element, and the matching note in
      a sidebar or under the screen ("1. Filters stay open on desktop, collapse on mobile").
    - Note interactions and open questions, not obvious things.

    ## Interaction (optional)
    - Light clicking is fine: tabs, a menu, going to the next screen. Keep script.js small.

    ## Checklist before you answer
    - [ ] Grayscale, no decoration; nothing looks final.
    - [ ] Hierarchy reads at a glance: squint and the most important thing still stands out.
    - [ ] Labels are real; key states and annotations are there.
    - [ ] Reply in 2-3 sentences with the structure and one question for the user. No code in the chat.
    """#

    static let doc = #"""
    # Make a document

    Printable documents: one-pagers, briefs, reports, case studies, resumes, datasheets, letters. They are read
    on paper or as a PDF, so clarity and rhythm matter more than effects.

    ## Format (Asteral pages)
    - Each page is `<section class="page">` directly inside `<body>`. Pages are A4: 794x1123 px at 96 dpi.
    - Margins 48-64 px. Nothing may overflow a page: when content does not fit, add a second page and move whole
      blocks (never split a heading from its first paragraph).
    - Print-friendly: no interactive elements, no hover effects, no fixed positioning, high contrast.

    ## Type
    - Body 11-13 px with line-height 1.45-1.6; headings 18-32 px; a title 32-44 px.
    - One text family, optionally a display family for the title and headings.
    - Paragraphs of 3-5 lines; line length under 85 characters (use two columns on wide content).

    ## Structure
    1. Title and a one-sentence summary of the point at the top. A reader who stops there still gets it.
    2. Key facts as a row of 2-4 big numbers or short callouts.
    3. Body sections with clear headings a reader can skim.
    4. A footer line: source, date, contact or page number (`Page 1 of 2`).

    ## Grids and rhythm
    - A 12-column grid; common splits are 8+4 (text and sidebar) or 6+6.
    - A baseline rhythm: space between sections is a multiple of the body line height (e.g. 18, 36, 54 px).
    - Tables: header row in a subtle tint, numbers right-aligned with tabular figures, hairline dividers.
    - Charts in SVG: direct labels, one accent color for the highlight, gray for context.

    ## Kinds
    - Resume: name and role at top, contact line, then experience in reverse order with dates right-aligned;
      achievements with numbers. One page unless asked.
    - Case study: problem, approach, result (with numbers), quote. A hero image area at the top.
    - Report or brief: summary, findings, recommendation, next steps; a short sources list at the end.
    - Datasheet: product name, one-line value, specs table, feature callouts, contact.

    ## Checklist before you answer
    - [ ] inspect_design reports no overflow and no text under 10 px.
    - [ ] The first third of page 1 states the point.
    - [ ] Consistent margins and heading styles on every page.
    - [ ] Reply in 2-3 sentences: what the document covers and one idea for a next pass. No code in the chat.
    """#
}
