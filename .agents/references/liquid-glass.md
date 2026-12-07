# Liquid Glass

Concepts and checks for macOS UI in Quill. Read before adding or changing a control, bar, sidebar, sheet, panel or overlay.

## Layers

- Glass is the functional layer: controls and navigation, above content.
- Content is text, output, lists, diffs and previews.
- Check: `scripts/lint-agent-rules.sh` (`glass-scope`) — glass is confined to registered control surfaces.
- Source: https://developer.apple.com/design/human-interface-guidelines/materials

## Depth, grouping and motion

- A glass bar supplies the material to the controls on it; glass on glass is a depth error.
- Check: `scripts/lint-agent-rules.sh` (`glass-nesting`).
- Nearby glass belongs in one group so shapes merge as they approach; container spacing follows layout spacing.
- Check: `scripts/lint-agent-rules.sh` (`glass-containers`).
- Moving glass needs an identity the system can follow; a fresh identity each render defeats the morph.
- Check: `scripts/lint-agent-rules.sh` (`glass-ids`).
- Avoid motion on frequent interactions; never let an animation block the next action.
- Source: https://developer.apple.com/documentation/swiftui/glasseffectcontainer

## Standard components

- Prefer the system component. A custom effect needs a reason the system cannot express the design; state the reason in the change.
- A custom background over system chrome only hides it.
- Source: https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass

## Custom glass

- Let the modifier supply shape and padding; match the shape to the control's role.
- `.interactive()` belongs on a surface that itself responds to the pointer.
- Do not clip a label to a shape the modifier already supplies.
- Source: https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:)

## Buttons

- A glass view has one focal action; a second prominent button is the ceiling.
- Open symbols read cleanly inside glass; an enclosed symbol draws a second circle.
- Tint takes a color, not a gradient.
- Source: https://developer.apple.com/design/human-interface-guidelines/buttons

## Scroll edges and sidebar

- Let the system bars own the scroll edge. A custom bar is an exception that must earn its legibility.
- One background-extension view per pane; rows and scrolling content do not get their own.
- Source: https://developer.apple.com/design/human-interface-guidelines/scroll-views

## Corners

- Derive a nested radius from its container; unrelated radii in one stack read as a mistake.
- Check: `scripts/lint-agent-rules.sh` (`glass-corners`).
- Apply the inset on the container once, then let the inner shape fill its slot.
- Scrollable content inside a rounded container uses the container's inner width.
- Source: https://developer.apple.com/documentation/swiftui/concentricrectangle

## Toolbars, sheets and popovers

- Group toolbar items by function; keep navigation and the primary action separate. Use a symbol or a text label in a group, not both, and label every symbol. Mirror toolbar actions in the menu bar.
- Keep one sheet at a time; macOS sheets are modal. Keep content clear of rounded corners.
- Source: https://developer.apple.com/design/human-interface-guidelines/toolbars

## Legibility and settings

- Glass adapts to Reduce Transparency, Increase Contrast and Reduce Motion. Fixed opacities, fixed colors and custom motion fight it.
- System colors and vibrancy keep text legible as the material changes; pair a tint with a symbol or label so color is not the only signal.
- Capture the custom effect under the active Reduce Transparency, Increase Contrast, Reduce Motion and appearance settings. Never change system settings; see [Live UI testing](../../AGENTS.md#live-ui-testing).
- Source: https://developer.apple.com/design/human-interface-guidelines/accessibility

## Quill spacing

- Keep the existing control metrics; standard components lay themselves out.
- Align optically: centre on the text or glyph, not its padded frame.
- Source: https://developer.apple.com/design/human-interface-guidelines/layout
