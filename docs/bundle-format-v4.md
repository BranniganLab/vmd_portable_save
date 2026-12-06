# Bundle format version 4

Version 4 extends the version 3 bundle layout. Supported version 2 and 3
bundles remain readable. Saving writes version 4. Opening an older bundle
leaves it untouched. Version 1 bundles still require their included loader.

The manifest can carry scene `metadata` with a `title` and `description`.
Notes belong to individual view catalog entries. A catalog entry can reference
a PNG thumbnail at `views/vN.png`, where `N` is its zero-based catalog
position. Loading tolerates absent thumbnails. The GUI attempts regeneration
when no usable image is available.

Molecules written from a live trajectory record the ordered `sourceFrames`.
The position in that list is the frame number used by saved views. The current
session tracks which live molecule and frame correspond to those records.
For a loaded bundle, live frame numbers follow the loaded trajectory order.
Reused version 2 molecular data can keep their dense channel files.

An incremental in-place save stages unchanged files using hard links where
supported and copies them otherwise. Saving elsewhere creates independent
files. Staging and destination validation happen before publication.
