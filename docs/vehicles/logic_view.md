# The Logic tab: programs as tiles

A processor's page has three tabs: Overview, Logic and Code. Logic shows the same program as Code,
as **tiles** on a board, for players who don't write code. Ctrl+E switches between Logic and Code;
a change in one shows in the other.

## Why "tiles"

They are flat, rectangular, snap into place and are laid side by side, like tiles. The word is
short and plain, needs no explaining, and isn't taken by anything else in the game (blocks are
parts; nodes are the rings on parts).

## What a player sees

* The processor's **inputs** on the left (teal), its **outputs** on the right (orange), **memories**
  (purple) and **numbers** with a name, and between them tiles of commands in words: Add, Subtract,
  Greater Than, Limit, Choose, Smallest, Sine, and so on.
* A tile is folded: a title, a second line with its name or the numbers it holds, a ring on the left
  for what goes in and the shape of what comes out on the right (round, square, half full, triangle:
  the shapes of the logic tool). With the mouse on it, or chosen, it unfolds into a list of its
  nodes (Add: A, B; Limit: Value, Low, High; Choose: If, Then, Else). Each node is linked to another
  tile or holds a number of its own. An empty node is 0; an output's empty When is "always".
* Tiles go **anywhere** on the board, in steps of 3 cells (`LogicGraph.STEP`, a little more than a
  tile is high, shown as faint dots): side by side or one above the other they stand with a small
  gap, never over each other. On the board a tile takes up 3 by 1 steps (`TILE`), a loop's frame
  as many as its size. A dragged tile moves step by step and lands where it is dropped; dropped
  on one other tile, the two swap places. Several tiles dragged together each take the free place
  nearest to where they were dropped.
* **Tools** on the right, from the top: **New Tile** (N: click the board, type a command; it
  fills in as you type, by title, code word or a word it's found by: "limit", "clamp", "+",
  "bigger"; afterwards the tool goes back to Select), **Delete** (X: click a tile or a link) and
  **Select** (S: click a tile to choose it, drag a box on the board to choose several, Shift to add
  to those chosen; drag tiles to move them; drag from a tile's right side onto another tile or
  node, or from an empty node's ring onto a tile, to link them; drag a link off a node to move or
  unlink it; Shift and drag from a tile's right side to give all its links to another tile, or let
  go on the board to drop them; Ctrl + click a tile's right side or a node's ring to hold its
  link, then click tiles one after another: held from a tile, each takes its value; held from a
  node, each gives it in turn, in place of the last. The link is held only while Ctrl is; letting go of it, a click on the board or Esc lets go). Then Undo, Redo, Tidy Up (lays every tile out again) and Show All.
* **Double-click the empty board** for a new tile there, whatever the tool. A right click puts New
  Tile and Delete away (back to Select).
* The **panel on the left** shows the chosen tile: what it does, and what can be set: a Number's
  value (0 if left empty) and its name in the code, an output's or memory's name, the name of any
  tile's value in the code, and each node: the tile it is linked to (with Unlink) or the number it
  holds. A change there changes the code at once (a Number of 5.6 is `let number = 5.6`, and
  every tile it is linked to takes it).
* The **hotbar** along the bottom: ten commands, kept in Settings (`editor` / `logic_hotbar`).
  Drag a tile or a command from the typing list onto a slot to keep it there; right-click a slot
  to empty it. Keys 1 to 0 give the chosen tiles that command; with nothing chosen they make a new
  tile with it; while a new tile's command box is empty they fill it in.
* Double-click a tile to change its command, or the name of an output, memory or number.
* **Undo and redo** (Ctrl+Z; Ctrl+Y or Ctrl+Shift+Z): every change, moving tiles, a frame's size
  and Tidy Up included (100 steps). **Ctrl+C, Ctrl+X, Ctrl+V** copy, cut and paste the chosen tiles
  (a loop with all it holds) with the links between them and those to inputs of the same name,
  also into another processor; pasted tiles go to the free place nearest the mouse, chosen, with a
  number added to names that are taken. Ctrl+A chooses all.
* The right or middle mouse button moves the view, whatever else is going on; the wheel zooms.
  The board reaches 12 steps right of and 4 below the furthest tile (at least 24 by 8 steps, at most
  133 by 133), from its top left corner: it grows as tiles are put further right or down (a dragged
  tile goes as far as the board was when the drag began), and the view stops 40 pixels past its edge.
* A processor only looked at (a locked vehicle) can be looked at but not changed.

## Loops

A **Loop** tile (green) heads a **frame**: the tiles inside the frame are what the loop does again
and again in one run, a round at a time. It is a `while` loop in the code.

* **While** (checked before each round; empty is "always") and **Stop** (checked after a round, the
  `break` of the code; empty is "never"). A new Loop holds 0 in While, so it does nothing until
  While is linked.
* A **Memory inside the frame** carries a value from one round to the next: **Start** is what it
  holds when the loop begins, **New Value** what it holds in the next round. Tiles after the loop
  take what it held when the loop ended. This is a variable the loop changes (`i += 1`).
* A tile takes values from its own frame and the frames around it, and from a loop's memories once
  the loop is over; nothing from inside a loop it isn't in. The board refuses a link that breaks
  this, and says why.
* Drag a tile into a frame to put it in the loop, out of it to take it out (refused if a link would
  then break the rule above). Drag the Loop tile to move the frame with all it holds; drag the
  corner at its bottom right to make the frame larger or smaller. A frame can't be put down over
  other tiles. Deleting a Loop leaves what it held in the program.
* An output set inside a loop is a tile in the frame; the same output set before or after the loop
  is a tile of its own outside it.
* A Memory outside loops has a fourth node, **Start When**: empty, it starts at the first run;
  linked, the first time Start When is on (a `keep` inside an `if`).

## How it works

The **code stays what is kept**. `LogicGraph` reads code that compiles into tiles (`from_code`) and
writes tiles as code (`to_code`); every change on the board writes the code and reads it back, so
both tabs always say the same thing. Where tiles are is kept with the part (setting `layout`:
a signature for each tile → its cell). Tiles that come from new code are placed by themselves.

* `LogicCode` (GDScript): reads and prints the processor language, with comments.
* `LogicWords`: every command in words: title, nodes, kinds, words it's found by, what it does.
  Functions come from `UnpProgram.get_functions()`, so a new function in C++ shows as a tile by
  itself (with a title and node names from its usage until it's given better ones in `FUNCTIONS`).
* `LogicGraph`: the tiles. Values flow along links; `if` becomes Choose tiles (and When on outputs
  and memories); `keep` becomes a Memory (inside an `if`: with Start When); `while` becomes a Loop
  with a Memory in its frame for each variable it changes, `break` its Stop (what follows a `break`
  that may have happened takes place only where it didn't). A variable made inside an `if` or a loop
  and used after it is kept from one run to the next in the code, so it is a Memory starting at 0.
  Written back, they become `let`, `keep`, `if` / `else if`, `while`, `break`, `x += 1` and
  `output(...)` lines much as a person would write them.
* `LogicBoard`: the board (drawing, mouse, keys, typing, hotbar, undo).

The UI self test turns every preset, every example and other programs into tiles and back, checks
that the new code runs exactly like the old over 60 runs with the same inputs and reads the same a
second time, makes and edits tiles through the board (double click, panel, dragging, swapping, the
right button, a loop made, filled, moved and made larger), turns 250 random programs with nested
ifs, loops, breaks and keeps into tiles and back the same way, and checks every command: as a tile with numbers in its nodes it gives what the same
command written as code gives, and that code as tiles and back gives it too. The world smoke test
builds a vehicle with a knob, a slider, a processor (A times B), a dial, a button, a light and a
servo, and checks that 6 times 7 reaches the dial and turns the servo to 42 degrees, that the button
lights the light, and that the vehicle goes to sleep when nothing moves.

## Limits

* A `keep` inside a `while` loop can't be shown as tiles (it would be a memory that starts again
  each time the loop gets to it): the Logic tab says so and the Code tab works as always. Every
  other program that compiles is shown.
* A loop with no end (While always on and nothing to Stop it) is allowed, as in the code: the
  processor stops it after 20000 steps and says so.
* Code changed on the Logic tab is written anew: spacing, the order of independent lines, and
  comments in the middle of a line may change (comments stay, attached to the line after them).
  What the program does never changes. Code with ifs and loops may come back in another form that
  does the same (an `if` inside a loop as a condition with a name, a variable a loop changes under a
  new name where the old value is still used).
