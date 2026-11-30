# BDD specification — trajectory export in the source format

Status: agreed specification for the planned version 2 implementation. These
scenarios are acceptance requirements, not claims about current behavior.

## Feature: Export the trajectory currently loaded in VMD

### Scenario: Save a DCD-backed molecule

**Given** a molecule was loaded from a PSF and DCD  
**When** the user saves its full configuration  
**Then** the saved trajectory is a DCD containing all currently loaded frames in their current order.

### Scenario: Preserve coordinate edits

**Given** the user has edited coordinates in loaded frames  
**When** the user saves and loads the configuration  
**Then** the loaded coordinates match the edited coordinates within the output format’s precision.

### Scenario: Preserve the loaded frame selection

**Given** the user loaded a subset of a trajectory or deleted frames  
**When** the user saves the configuration  
**Then** the export contains exactly the frames currently present in VMD.

### Scenario: Identify the trajectory format among structure inputs

**Given** a molecule was loaded from a PSF, PDB, and DCD  
**When** the user saves the configuration  
**Then** the trajectory is exported as DCD.

### Scenario: Combine inputs of the same format

**Given** several DCD files were loaded into one molecule  
**When** the user saves the configuration  
**Then** one DCD contains the molecule’s current frames in their current order.

### Scenario: Default to DCD for ambiguous or absent source formats

**Given** a molecule has no source trajectory or has multiple source trajectory formats  
**When** the user saves the configuration  
**Then** the trajectory is exported as DCD  
**And** the save result explains that DCD was selected.

### Scenario: Save coordinate-only input

**Given** a molecule’s coordinates came only from a coordinate file such as PDB  
**When** the user saves the configuration  
**Then** the export uses that format if its writer supports the current frame count.

### Scenario: The source format cannot be written

**Given** the source format is identifiable  
**And** its writer is unavailable or cannot represent the required frames  
**When** the user attempts to save  
**Then** saving fails with a readable explanation identifying the molecule and format  
**And** an existing destination configuration remains intact.

## Feature: Preserve VMD data beyond the trajectory format

### Scenario: Preserve user channels

**Given** atoms have frame-dependent values in `user`, `user2`, `user3`, and `user4`  
**When** the configuration is saved and loaded  
**Then** all four channels retain their values for every atom and frame  
**And** the channels are stored in binary form.

### Scenario: Preserve periodic cells

**Given** periodic cell lengths and angles vary between frames  
**When** the configuration is saved and loaded  
**Then** each frame retains its six cell values, including unset cells  
**And** cell preservation does not depend on the trajectory format’s cell support.

### Scenario: Preserve the live scene during saving

**Given** a scene has selected frames, representations, visibility, and camera settings  
**When** saving succeeds or returns an error  
**Then** those live settings remain as they were before saving.

## Feature: Handle large trajectories

### Scenario: Save and load more than 2 GB of trajectory data

**Given** the combined trajectory records exceed 2 GB  
**When** the user saves and loads the configuration  
**Then** the operation does not construct a whole-trajectory Tcl value  
**And** auxiliary data is processed incrementally  
**And** the operation completes without Tcl’s maximum-value-size error.

### Scenario: Detect invalid binary data

**Given** a user-channel or cell file is truncated, has an incorrect record count, or contains invalid numeric values  
**When** the user loads the configuration  
**Then** loading fails with a readable data-validation error  
**And** any molecules created by the failed load are removed.

## Feature: Publish a validated portable configuration

### Scenario: Validate the exported trajectory

**Given** trajectory export has completed  
**When** the save validates the staged configuration  
**Then** an isolated VMD process reads the exported trajectory  
**And** its atom count, frame count, frame order, and coordinates are checked against the captured state within format precision.

### Scenario: Validation fails or crashes

**Given** the exported trajectory cannot be validated  
**When** the validation process reports an error, exits abnormally, or logs a crash  
**Then** the save reports failure  
**And** the staged configuration is not published  
**And** an existing destination remains intact.

### Scenario: Load after relocation

**Given** a configuration has been saved successfully  
**And** the original topology and trajectory files are unavailable  
**And** the configuration directory has been moved  
**When** the user loads it  
**Then** its topology, trajectory, user channels, cells, views, and appearance are reconstructed from the saved directory.

## Feature: Use configuration format version 2

### Scenario: Write a new configuration

**When** a configuration is saved  
**Then** its manifest declares version 2  
**And** identifies the trajectory format and file, atom and frame counts, and binary auxiliary files  
**And** trajectory coordinates are not stored in `frames.tcldata`.

### Scenario: Load an older configuration with the updated tool

**Given** a configuration uses version 1  
**When** the updated `portable_load` attempts to load it  
**Then** loading stops with a clear version-compatibility message  
**And** directs the user to open it with its included loader before saving again.

### Scenario: Overwrite an older configuration

**Given** the destination contains a version 1 configuration  
**When** the updated tool is asked to overwrite it  
**Then** it refuses and asks for a new destination.

## Feature: Test without creating frames using animate dup

### Scenario: Prepare automated test trajectories

**Given** an automated test requires multiple frames  
**When** its fixtures are prepared  
**Then** frames are loaded from checked-in coordinate or trajectory fixtures  
**And** the standard tests and diagnostic runner do not call `animate dup`.

### Scenario: Load a saved trajectory

**When** the new loader reconstructs a molecule’s frames  
**Then** it creates those frames through the trajectory reader  
**And** it does not call `animate dup`.

### Scenario: Keep the historical crash reproducer separate

**Given** the repository retains the reproducer for the `animate dup`-associated VMD crash  
**When** the normal acceptance suite runs  
**Then** that reproducer is excluded and clearly labelled as a separate diagnostic.

### Scenario: Accept the normal Linux workflow

**Given** stable VMD 2.0.0 on Linux has loaded a PSF and existing DCD  
**When** coordinates are edited, the configuration is saved, the original molecule is deleted, the configuration is loaded, and VMD exits  
**Then** the saved state is reproduced  
**And** no deletion or shutdown crash occurs  
**And** any crash is reported as failure even if VMD returns exit status zero.

### Scenario: Deliver changes for remote testing

**Given** implementation and local verification are complete  
**When** Linux test instructions are provided  
**Then** all required code and fixtures have been committed  
**And** the instructions identify the commit and commands to run in the system terminal.
