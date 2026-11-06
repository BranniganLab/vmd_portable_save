# Worked v1 bundle

These are all data files for a two-view bundle. The generated `restore.tcl`
program is a later checkpoint. The initial view shows m0 and hides m1.
Switching to the saved view hides m0 and shows m1 at its third frame.

## `manifest.tcldata`

```text
owner portable-vmd-snapshot
version 1
initialView current
molecules {
  m0 {name {Changing cell} atomCount 2 frameCount 3
      atoms molecules/m0/atoms.tcldata bonds molecules/m0/bonds.tcldata
      frames molecules/m0/frames.tcldata cells molecules/m0/cells.tcldata}
  m1 {name {Unset cell} atomCount 1 frameCount 3
      atoms molecules/m1/atoms.tcldata bonds molecules/m1/bonds.tcldata
      frames molecules/m1/frames.tcldata cells molecules/m1/cells.tcldata}
}
views {{id current note {} file views/v0.tcldata}
       {id viewmaster:5 note {Third frame} file views/v1.tcldata}}
shared shared.tcldata
diagnostics {{code CLIPPING_UNAVAILABLE subject viewmaster:5 action omit
              message {ViewMaster did not record clipping planes for this view.}}}
```

## `shared.tcldata`

```text
materials {}
display {projection Perspective}
selectionMacros {}
```

## `molecules/m0/atoms.tcldata`

```text
fields {name type element atomicnumber resname resid insertion chain segname altloc occupancy beta mass charge radius}
rows {{C C C 6 MOL 1 {} A S {} 1 0 12 0 1.7}
      {O O O 8 MOL 1 {} A S {} 1 0 16 0 1.5}}
```

## `molecules/m0/bonds.tcldata`

```text
{{1 2 double}} {{0 2 double}}
```

## `molecules/m0/frames.tcldata`

```text
{0 0 0 0 0 0 0} {1 0 0 0 0 0 0}
{0 1 0 1 2 3 4} {1 1 0 0 0 0 0}
{0 2 0 5 6 7 8} {1 2 0 0 0 0 0}
```

## `molecules/m0/cells.tcldata`

```text
10 11 12 90 90 90
11 12 13 80 85 95
12 13 14 81 86 96
```

## `molecules/m1/atoms.tcldata`

```text
fields {name type element atomicnumber resname resid insertion chain segname altloc occupancy beta mass charge radius}
rows {{He He He 2 HEL 1 {} B S {} 1 0 4 0 1.4}}
```

## `molecules/m1/bonds.tcldata`

```text
{}
```

## `molecules/m1/frames.tcldata`

```text
{3 0 0 0 0 0 0}
{3 1 0 0 0 0 0}
{3 2 0 0 0 0 0}
```

## `molecules/m1/cells.tcldata`

```text
0 0 0 90 90 90
0 0 0 90 90 90
0 0 0 90 90 90
```

## `views/v0.tcldata`

```text
molecules {
  m0 {displayed 1 fixed 0 active 1 frame 0
      transforms {{{1 0 0 0} {0 1 0 0} {0 0 1 0} {0 0 0 1}}
                  {{1 0 0 0} {0 1 0 0} {0 0 1 0} {0 0 0 1}}
                  {{1 0 0 0} {0 1 0 0} {0 0 1 0} {0 0 0 1}}
                  {{1 0 0 0} {0 1 0 0} {0 0 1 0} {0 0 0 1}}}
      reps {{style {Lines 1} selection all color Name material Opaque
              enabled 1 periodicDirections xX periodicImages 2
              selectionUpdate 0 colorUpdate 0 scaleRange {0 1}
              smoothing 0 drawFrames now clipPlanes {
                  0 {center {1 2 3} normal {0 0 1} color {0.5 0.5 0.5} status 1}
                  1 {center {0 0 0} normal {0 0 1} color {0.5 0.5 0.5} status 0}
                  2 {center {0 0 0} normal {0 0 1} color {0.5 0.5 0.5} status 0}
                  3 {center {0 0 0} normal {0 0 1} color {0.5 0.5 0.5} status 0}
                  4 {center {0 0 0} normal {0 0 1} color {0.5 0.5 0.5} status 0}
                  5 {center {0 0 0} normal {0 0 1} color {0.5 0.5 0.5} status 0}
              }}}}
}
colors {assignments {Display {Background black}}
        rgb {} scale {}}
```

## `views/v1.tcldata`

```text
molecules {
  m1 {displayed 1 fixed 0 active 1 frame 2
      transforms {{{0 -1 0 0} {1 0 0 0} {0 0 1 0} {0 0 0 1}}
                  {{1 0 0 0} {0 1 0 0} {0 0 1 0} {0 0 0 1}}
                  {{1 0 0 0} {0 1 0 0} {0 0 1 0} {0 0 0 1}}
                  {{1 0 0 0} {0 1 0 0} {0 0 1 0} {0 0 0 1}}}
      reps {{style {Lines 1} selection all color Name material Opaque
              enabled 1 periodicDirections {} periodicImages 1
              selectionUpdate 0 colorUpdate 0 scaleRange {0 1}
              smoothing 0 drawFrames now clipPlanes unavailable}}}
}
colors {assignments {Display {Background white}}
        rgb {} scale {}}
```
