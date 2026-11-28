# Changelog

## 0.7.2
- New "Fade duration" slider (Visibility page): how long a full fade takes, from 0.1 to 2 seconds (default 0.2). Longer is smoother. It applies to the copies and to the original bars.

## 0.7.1
- New options "Align horizontally" and "Align vertically" (General page): keep the copies centered on the original bars along that axis. They follow the originals when those move; the other axis can still be dragged. With both on, the copies sit on top of the originals (pairs well with "Swap with copies").
- Fixed: the "Swap with copies" button text barely fit in its box. The quick set buttons are now as wide as their text.

## 0.7.0
- New logo, used for the addon list, the minimap icon, the options window and the Settings panel.
- New "Original bars" options: fade Blizzard's action bars when a condition applies ("Always", "The copies are visible", or any of the usual conditions), with their own opacity and "Show them while the mouse is over them". They are only made transparent, so keybinds keep working; they come back while Edit Mode is open. Only the bars you copy are affected.
- Redesigned options window: header with the logo, a sidebar with pages (General, Visibility, Original bars, Bars, Display, Interaction) and framed sections. "All" and "None" buttons for the bars, quick presets for the original bars, and a list of commands.

## 0.6.3
- Fixed: "Mouse over it" never applied, so with it in "Show when" the copies never showed. It checked a single invisible point instead of the area the copies cover.
- Fixed: a "Hide when" condition that applied right when combat started (for example "Moving") kept the copies without mouse and clicks for the whole fight, even after it stopped applying.
- Fixed: the copies couldn't be dragged close to some screen edges, and could still end up partly off screen. The copies themselves are now kept on screen.
- Fixed: the default position could be saved at login, before Edit Mode placed the bars, leaving the copies in the wrong spot. It's now saved a moment after entering the world.

## 0.6.2
- Fixed: copies hidden in combat still showed tooltips and the hover glow. Right before combat starts, if the copies will be hidden during the fight, they lose all mouse interaction (hover and clicks) until it ends, the same way UI Visibility does it.
- Invisible copies never show a tooltip or glow when the mouse passes over them, also if they become hidden in the middle of a fight.

## 0.6.1
- Lower CPU use. Since 0.5.4 every copy asked its original "are you pressed?" every frame (about 7,000 times per second). Now a copy only checks when something that can press it happens (click, keybind, mouse entering or leaving), and follows it frame by frame only while it's held.
- Instead of looking at all copies every frame, copies with changes go into a queue and only those are updated.

## 0.6.0
- Glowing Bars support: if Glowing Bars is installed, the copies are registered through its public API (`GlowingBars.RegisterButton`), so its glows (missing buffs, cooldowns back, procs, reagents, old ranks) also show on the copies, with the same look and per-bar settings.
- The copies are now created as soon as the addon loads, so addons that list buttons at login find them.
- Glowing Bars' "fade bars" option can't make a glowing copy show while Mirror Bars has the copies hidden.

## 0.5.6
- Fixed: with "Click to use", the pressed glow stayed on if you held a copy and released the click somewhere else. It now turns off when the mouse leaves the copy (and back on if it returns still held), when the click is released, and as a fallback when no mouse button is down.

## 0.5.5
- "Click to use" now works like the original buttons with the mouse: the ability goes off when you release the click over the copy, and moving away before releasing cancels it. Before, it went off as soon as you pressed.

## 0.5.4
- The pressed glow now shows on the copies while the original button is held down (keybind or click), and while a copy is clicked with "Click to use" on.

## 0.5.3
- Fixed: once the copies got hidden (seen when entering water), they never came back. The update loop ran on the copies' own frame, which stops running while hidden. It now runs on a separate frame that is never hidden.
- If an original button can't be measured for a moment, its last known position is used instead of hiding the copies.

## 0.5.2
- The hover glow of the original buttons now shows on the copies too, also with "Click to use" on and with tooltips off.

## 0.5.1
- Lower CPU use: when Blizzard changes one part of a button (for example the hotkey color during range checks), only that part of the copy is updated instead of the whole button.
- Fixed: the copies could disappear and stay hidden if the original buttons couldn't be measured for a moment. They now retry every 2 seconds.
- New `/mbars status`: tells why the copies aren't visible (hidden, opacity, conditions, position).
- New `/mbars cpu`: measures for 10 seconds which parts of the addon use the most time and prints the result in chat.

## 0.5.0
- Much lower CPU use. The copies used to copy every part of every button 10 times per second. Now they update only the buttons Blizzard actually changed, right away, with a full check every 2 seconds as a safety net.
- Nothing is copied while the copies are invisible; they catch up when they appear again.
- The fade only runs while the opacity is changing.

## 0.4.3
- Fixed: before the copies were moved for the first time (or after Reset position), they still shifted a little when an item was placed in an empty slot. The default position is now calculated once and saved.

## 0.4.2
- Fixed: with "Click to use" on, clicking a copy of Action Bar 1 used the ability from the wrong page (the one without stance). A secure pager now follows stances, forms, bar paging, vehicles and override bars, also in combat.
- Fixed: the copies still shifted when an ability was placed in an empty, hidden slot. Each copy is now placed from its original's own position on screen, so the width of the bars no longer matters. Your saved position is reset once by this change.

## 0.4.1
- Fixed: the copies shifted sideways when an ability was placed in an empty, hidden slot. The size of the copies is now measured from whole bars, empty slots included, so it stays the same.

## 0.4.0
- Fixed: unticking a bar in "Bars to copy" didn't save, so it came back ticked and the bar kept being copied.
- New option "Click to use abilities": clicking a copy uses the ability. The main bar follows paging, stances and vehicles like the original. While on, the copies can't be moved or rearranged in combat (they still fade); those changes wait until combat ends.
- New option "Drag and drop to change abilities": place or remove spells, items and macros on the copies, out of combat. The original bar changes too. Respects "Lock Action Bars" (hold Shift to drag off).

## 0.3.0
- New options window. It can be moved, stays open while you play and closes with Escape. Open it with /mbars, the minimap icon, the addons button next to the minimap, or Settings > AddOns > Mirror Bars.
- Options: show or hide the copies, size, unlock to move, reset position, which bars to copy, tooltips, keybinds, macro names, item counts and proc glow.
- Visibility: "Show when" and "Hide when" with the same conditions as UI Visibility (mouse over, combat, target, group, mounted, moving and more), opacity for each, and smooth fading.
- Minimap icon: uses LibDBIcon when another addon has loaded it, so it looks like the other addon icons. Left-click opens the options, right-click unlocks the copies.
- Cooldowns now copy the look of the original (edge, swipe, bling, colors) and the thin recharge edge of spells with charges.

## 0.2.0
- Copies now look like the in-game buttons: every texture, mask and text of the original button is cloned with the same art, layer, anchors, font and colors.
- Copies follow the original's hover highlight, pressed and checked states, equipped item border, macro names and proc glow.

## 0.1.1
- Fixed an error in combat when cooldowns use secret values. Copies now read the cooldown from the API as a duration object, which addons are allowed to use.

## 0.1.0
- First version.
- Read-only copies of every visible Blizzard action bar, in the same arrangement, scaled down.
- Copies show icons, cooldowns, keybinds, counts, range and usable colors, active state and tooltips. Clicks go through them.
- `/mbars unlock`, `lock`, `scale <0.3-2>` and `reset`.
