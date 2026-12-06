# Liquid Glass

Rules for building macOS UI in Quill with Apple's Liquid Glass. Read before adding or changing any control, bar, sidebar, sheet, panel or overlay.

## Two layers

- Liquid Glass is the functional layer: controls and navigation. It floats above content.
- Content is the layer below: editor text, console output, file lists, diffs, previews.
- Put glass on the functional layer only.
- Use a standard material, not glass, for surfaces inside the content layer, such as an app background or a transient panel that sits with content.
- Source: https://developer.apple.com/design/human-interface-guidelines/materials

## No glass on glass

- Never place a glass view inside another glass view.
- A control that already sits on a glass bar takes no glass of its own; the bar supplies it.
- Source: https://developer.apple.com/design/human-interface-guidelines/materials

## Standard components first

- Windows, toolbars, sidebars, sheets, popovers and buttons adopt Liquid Glass when built with the current SDK. Do not rebuild it.
- Remove custom backgrounds, strokes, gradients and shadows from toolbars, sidebars, sheets and popovers. A custom background sits over the system effect and hides it.
- Reach for a custom effect only when the system component cannot express the design. Say in the change why the standard component is not enough.
- Source: https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass

## Custom glass

- Apply `.glassEffect(_:in:)` to one control-sized view, never to a container of content.
- Pass a shape that matches the control's role: `.capsule` for a pill, `.rect(cornerRadius:)` for a panel-sized surface.
- Add `.interactive()` only when the surface itself responds to the pointer.
- Let the modifier supply the padding and the shape. Do not clip the label to a shape as well.
- Source: https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:)

## Grouping and morphing

- Wrap every set of nearby glass views in `GlassEffectContainer(spacing:)`.
- Set the container spacing at or below the layout spacing so shapes merge as they approach.
- Give each glass view a stable identity with `.glassEffectID(_:in:)` when it appears, disappears or moves, so the system morphs instead of fading.
- Source: https://developer.apple.com/documentation/swiftui/glasseffectcontainer

## Buttons

- Use `.buttonStyle(.glass)` for neutral and secondary actions.
- Use `.buttonStyle(.glassProminent)` for the single primary action, with a solid `.tint(_:)`; the tint takes a color, not a gradient.
- Choose the shape with `.buttonBorderShape()`; never apply a shape or a background to the label.
- Allow for the roughly 13pt of padding the glass style adds inside the shape.
- Keep one prominent action per view. Two is the ceiling.
- Use open SF Symbols in glass buttons: `plus`, `xmark`, `trash`. An enclosed symbol such as `plus.circle` draws a second circle inside the glass shape.
- Source: https://developer.apple.com/design/human-interface-guidelines/buttons

## Scroll edges

- Do not draw a divider or a filled strip under a toolbar or above content that scrolls.
- Register a custom bar for `.scrollEdgeEffectStyle(_:for:)` and keep the automatic style unless it fails legibility.
- Leave the system bars to apply their own effect.
- Apply one effect per pane, and give panes that sit side by side the same effect height.
- Source: https://developer.apple.com/design/human-interface-guidelines/scroll-views

## Sidebar

- Let the sidebar float in the glass layer; do not give it an opaque fill or a top divider of its own.
- Extend detail content under the sidebar with `.backgroundExtensionEffect()` on a single background view, such as a hero image or a full-width canvas.
- Apply the extension effect to one view, not to each row or to scrolling content.
- Source: https://developer.apple.com/design/human-interface-guidelines/sidebars

## Corners

- Let standard components keep their corner radius; do not override it.
- For a custom shape inside a rounded container, derive the radius from the container instead of hard-coding one: `ConcentricRectangle`, or `containerShape(_:)` with a rounded shape, plus `.concentric(minimum:)` when the container corner may resolve to square.
- Match nested radii: an inner surface uses the outer radius minus its inset. Two unrelated radii in one stack read as a mistake.
- Apply the inset on the container only. Pad the container once, then let the inner shape fill its slot; a second padding on the inner item makes the gap at the ends differ from the gap at the top and bottom.
- Give the inner shape's container `.containerShape(_:)` with the container's shape and draw the inner surface with `ConcentricRectangle`, so its radius follows the container and any height change.
- Size content that scrolls inside a rounded container from the container's inner width, both insets removed, so the content ends where the shape ends.
- Source: https://developer.apple.com/documentation/swiftui/concentricrectangle

## Toolbars

- Group items by function, three groups at most.
- Separate groups with `ToolbarSpacer(.fixed)`, not with a `Divider` or padding.
- Keep navigation and the primary action in their own group.
- Hide the shared glass around an item that should read as bare status or a logo with `.sharedBackgroundVisibility(.hidden)` on the `ToolbarItem`, never on the view inside it.
- Show a symbol or a text label in a group, not both mixed; label every symbol for accessibility.
- Make every toolbar action available in the menu bar as well.
- Source: https://developer.apple.com/design/human-interface-guidelines/toolbars

## Sheets and popovers

- Use `.sheet` and `.popover`; both take the current material and the larger corner radius.
- Keep content clear of the sheet's rounded corners.
- Remove any visual-effect background added to the sheet or popover content.
- Keep one sheet at a time; close the first before opening the next.
- macOS sheets are modal: the parent window dims and cannot be used until the sheet closes.
- Source: https://developer.apple.com/design/human-interface-guidelines/sheets

## Legibility and settings

- Glass adapts to Reduce Transparency, Increase Contrast and Reduce Motion on its own. Do not fight it with fixed opacities, fixed colors or custom motion.
- Use system colors and vibrancy for text and symbols on glass. A hard-coded color loses contrast when the material changes.
- Never encode meaning in color alone; pair a tint with a symbol or a label.
- Test a custom effect with all three settings on, and in light and dark appearance.
- Avoid motion on frequent interactions, and never make an animation block the next action.
- Source: https://developer.apple.com/design/human-interface-guidelines/accessibility

## Quill spacing

Quill's control metrics stay as they are: 22pt list rows, 28pt bars, 8pt horizontal inset, 4pt vertical inset, 5pt control corner radius, 2pt gaps inside a control group.

- Apply those metrics to layout and content. Do not apply them to a glass control: the button style and the effect carry their own padding and shape.
- Prefer system spacing over a hand-tuned inset where a standard component already lays itself out.
- Align optically, not mathematically. Centre and align by what the eye reads as the element's mass: the text, not the box around a text and its small accessory glyphs; the glyph, not its padded frame.
- A 5pt radius on a control that sits inside a window corner is not concentric with it. Use a standard control, or derive the radius from the container, before adding a new custom shape.
- Source: https://developer.apple.com/design/human-interface-guidelines/layout

## Checklist

- [ ] Glass only on controls and navigation, never on content.
- [ ] No custom background, stroke or divider on a toolbar, sidebar, sheet or popover.
- [ ] Every custom glass view is inside a `GlassEffectContainer`, with `.glassEffectID` where it moves.
- [ ] Buttons use `.glass` or `.glassProminent` and `.buttonBorderShape()`; one prominent action per view.
- [ ] Open SF Symbols inside glass controls.
- [ ] Scroll edges come from `.scrollEdgeEffectStyle`, not from dividers.
- [ ] Sidebar floats; background content uses `.backgroundExtensionEffect()` once.
- [ ] Corner radii are standard or concentric.
- [ ] Toolbar groups use `ToolbarSpacer`; bare items hide the shared background on the item.
- [ ] The change holds up with Reduce Transparency, Increase Contrast and Reduce Motion on.
