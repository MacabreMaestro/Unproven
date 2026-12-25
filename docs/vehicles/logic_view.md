# The Logic tab: programs as tiles

A processor's page has three tabs: Overview, Logic and Code. Logic shows the same program as Code,
as **tiles** on a grid, for players who don't write code. Ctrl+E switches between Logic and Code;
a change in one shows in the other.

## Why "tiles"

They are flat, rectangular, snap to a square grid and are laid side by side, like tiles. The word is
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
* The grid is made of **slots**, one tile each. A dragged tile moves slot by slot and lands in the
  slot it is dropped on; dropped on another tile, the two swap places. Several tiles dragged
  together each take the free slot nearest to where they were dropped.
* **Tools** on the right, from the top: **New Tile** (N: click an empty slot, type a command; it
  fills in as you type, by title, code word or a word it's found by: "limit", "clamp", "+",
  "bigger"; afterwards the tool goes back to Select), **Delete** (X: click a tile or a link) and
  **Select** (S: click a tile to choose it, Shift and drag a box to choose several, drag tiles to
  move them, drag from a tile's right side onto another tile or node to link them, drag a link off a
  node to unlink it). Then Undo, Redo, Tidy Up (lays every tile out again) and Show All.
* **Double-click an empty slot** for a new tile there, whatever the tool. A right click puts New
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
* Drag the empty grid, or use the middle or right mouse button, to move the view; the wheel zooms.
  The board has 36 by 133 slots.
* A processor only looked at (a locked vehicle) can be looked at but not changed.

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
  and memories); `keep` becomes a Memory. Written back, they become `let`, `keep`, `if` / `else if`,
  `x += 1` and `output(...)` lines much as a person would write them.
* `LogicBoard`: the board (drawing, mouse, keys, typing, hotbar, undo).

The UI self test turns every preset, every example and other programs into tiles and back, checks
that the new code runs exactly like the old over 60 runs with the same inputs and reads the same a
second time, makes and edits tiles through the board (double click, panel, dragging, swapping, the
right button), and checks every command: as a tile with numbers in its nodes it gives what the same
command written as code gives, and that code as tiles and back gives it too. The world smoke test
builds a vehicle with a knob, a slider, a processor (A times B), a dial, a button, a light and a
servo, and checks that 6 times 7 reaches the dial and turns the servo to 42 degrees, that the button
lights the light, and that the vehicle goes to sleep when nothing moves.

## Limits

* A program with a `while` loop, a `keep` inside an `if`, or a variable made inside an `if` and used
  after it can't be shown as tiles yet: the Logic tab says so and the Code tab works as always.
* Code changed on the Logic tab is written anew: spacing, the order of independent lines, and
  comments in the middle of a line may change (comments stay, attached to the line after them).
  What the program does never changes.
