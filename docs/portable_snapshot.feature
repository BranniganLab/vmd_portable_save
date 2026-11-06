# Repository root: /Users/grace/work/Research/Workshop/vmd_portable_save/vmd_portable_save
# Companion contract: docs/behavior-spec.md (relative to the repository root).
Feature: Portable molecular state snapshots
  As a researcher using VMD
  I want to save selected views with their molecular data
  So that I can restore the state independently of my original session and files

  @contract @capture
  Scenario: Save the current view by default
    Given a molecular scene is loaded in VMD
    When I save to a new directory without specifying views
    Then the bundle contains the current view
    And it does not include other ViewMaster views
    And the bundle declares its format version and relative data paths
    And VMD's built-in state saver is not called

  @contract
  Scenario: Describe a portable multi-view trajectory in the v1 schema
    Given the worked example declares two molecules and three frames per molecule
    When I resolve its manifest paths and read its Tcl data records
    Then each view uses bundle-local molecule IDs
    And the first view is the initial view
    And each coordinate frame has a corresponding six-value cell record
    And the example includes changing and unset cells without original file paths

  @capture
  Scenario: Include molecules based on visibility across selected views
    Given molecule A is displayed with an enabled representation in view one
    And molecule B is displayed with an enabled representation only in view two
    And molecule C is hidden in both views
    And molecule D has only disabled representations in both views
    When I save views one and two
    Then molecules A and B are included
    And molecules C and D are not included
    And all representations of A and B are retained with their visibility states

  @capture
  Scenario: An empty selection does not exclude an enabled molecule
    Given a displayed molecule has an enabled representation selecting no atoms
    When I save the current view
    Then that molecule is included

  @capture @data
  Scenario: Saving preserves the live scene
    Given each loaded molecule has a selected frame and camera transforms
    And ViewMaster contains saved views
    When a save completes or fails after inspecting trajectory frames
    Then the selected frames and camera transforms are unchanged
    And representations and global appearance are unchanged
    And ViewMaster views and original input files are unchanged
    And ViewMaster autosave has not run

  @data
  Scenario: Export complete molecular data rather than represented atoms only
    Given an included molecule has three loaded frames
    And its visible representation selects only a subset of atoms
    And its in-memory coordinates differ from the original input file
    When I save the current view
    Then all atoms and all three in-memory frames are exported
    And required atom attributes and bond information are preserved
    And user, user2, user3, and user4 values match for every atom and frame
    And coordinates are not wrapped, unwrapped, aligned, or recentered

  @data @restore
  Scenario Outline: Preserve unit cells across every frame
    Given an included trajectory has <cell_kind> unit-cell information
    When I save and restore the bundle
    Then every frame has the original a, b, c, alpha, beta, and gamma values
    And no cell values are inferred from coordinates

    Examples:
      | cell_kind                         |
      | constant orthorhombic              |
      | non-orthogonal                     |
      | frame-dependent lengths and angles |
      | unset                             |

  @data @restore
  Scenario: Restore periodic representations
    Given a representation uses periodic replication directions and image counts
    When I save and restore its view
    Then cell parameters are restored before that representation is applied
    And its periodic replication directions and image counts match the saved values

  @capture @restore
  Scenario: Preserve representation-local clipping
    Given two current representations have different clipping plane settings
    When I save and restore the current view
    Then each representation has its original clipping plane settings
    When I switch to a saved view with unavailable historical clipping
    Then those representations use default clipping planes
    And the bundle reports that the historical clipping settings were unavailable

  @restore @end_to_end
  Scenario: Restore after moving the bundle
    Given I have saved a bundle
    And its original molecular input files are unavailable
    And I have moved the bundle to a path containing spaces and non-ASCII characters
    When I source its restore entrypoint in an empty VMD workspace
    Then molecular data is loaded entirely from the bundle
    And the initial view and shared appearance are restored
    And no file-location or molecule-mapping dialog is shown

  @data @restore
  Scenario: Restore automatically from a bundled PSF and captured trajectory
    Given a molecule was loaded from a PSF and a DCD
    And its in-memory trajectory differs from the original DCD
    When I save with PSF-backed restore enabled for that molecule
    And I restore the relocated bundle with the original PSF and DCD unavailable
    Then VMD loads the bundled PSF automatically as the topology base
    And the restored frames, cells, and user channels match the captured data
    And no file-selection dialog appears during restore

  @restore
  Scenario: Restore alongside existing molecules
    Given the workspace already contains a molecule
    When I restore a valid bundle
    Then a warning appears before reconstruction begins
    And it explains that global appearance may affect existing molecules
    And restoration continues without deleting the existing molecule
    And imported molecules are mapped to their newly assigned VMD IDs
    And switching bundle views does not change the existing molecule's representations or transforms

  @views
  Scenario: Select all views
    Given ViewMaster contains two saved views
    And the current scene differs from both
    When I save with the all-views option
    Then the bundle contains both saved views and the current view
    And restoration initially displays the current view

  @views
  Scenario: Select specific saved views
    Given ViewMaster contains views one, two, and three
    When I request views three and one in that order
    Then the bundle contains only those views in that order
    And restoration initially displays view three
    And view listing reports their stable IDs and notes

  @views
  Scenario: Switch views without ViewMaster installed
    Given a multi-view bundle has been restored without the ViewMaster plugin
    When I select another bundled view using portable_view
    Then its representations, visibility, camera transforms, colors, and frames are applied
    And shared materials and display settings remain those captured at export
    And included molecules absent from that view are hidden

  @views
  Scenario: Reject an unknown requested view
    When I request a view ID that does not exist
    Then saving fails with the unknown ID and available choices
    And no completed bundle is published

  @mapping
  Scenario: Resolve ambiguous saved molecule associations
    Given a selected ViewMaster view cannot be confidently matched to loaded molecules
    When I save that view
    Then a Tk dialog identifies the ambiguous view and saved molecule slots
    And it shows each slot's representations and selections
    And choices display current molecule IDs and names
    When I explicitly map all slots to compatible loaded molecules and confirm
    Then selections and frame bounds are checked
    And the resolved mapping is used in the bundle
    And I am not required to recreate the saved view

  @mapping
  Scenario: A mapping refers to an unavailable frame
    Given the mapping dialog is open
    When I confirm a molecule without a frame required by the saved view
    Then the dialog reports the affected slot and frame
    And I can revise the mapping or cancel
    And no completed bundle is published from the invalid mapping

  @mapping @safety
  Scenario: Cancel an ambiguous mapping
    Given the mapping dialog is open during a save
    When I cancel
    Then saving is aborted
    And no incomplete bundle is published
    And any previous destination bundle and the live scene remain unchanged

  @mapping
  Scenario: Ambiguous mapping requires graphical VMD
    Given a selected saved view has ambiguous molecule associations
    And Tk is unavailable
    When I save
    Then saving stops with an explanation that the mapping dialog requires graphical VMD
    And no association is guessed

  @safety
  Scenario Outline: Protect destination contents
    Given the destination is <destination>
    When I save with overwrite <overwrite>
    Then the result is <result>

    Examples:
      | destination                         | overwrite | result                                  |
      | a new directory                     | disabled  | a completed bundle                      |
      | an empty directory                  | disabled  | a completed bundle                      |
      | a recognized existing bundle        | disabled  | an error leaving all contents unchanged |
      | a recognized existing bundle        | enabled   | replacement after successful validation |
      | a directory with unrelated contents | enabled   | an error leaving all contents unchanged |
      | a bundle with unrelated extra files | enabled   | an error leaving all contents unchanged |

  @safety
  Scenario: Export fails before publication
    Given I am explicitly overwriting a recognized bundle
    When writing or validation of the staged export fails
    Then the existing bundle remains usable and unchanged
    And the error identifies the failed operation
    And staged output is not presented as a completed bundle

  @safety
  Scenario: Strict restore rejects an unsupported visual capability
    Given the destination VMD lacks a capability used by the saved scene
    When I restore with the default compatibility policy
    Then preflight reports the unsupported capability
    And reconstruction does not begin

  @safety
  Scenario: Best-effort restore reports visual differences
    Given the destination VMD lacks a nonessential visual capability
    When I explicitly request best-effort restoration
    Then supported state is restored
    And every omitted or substituted feature is reported

  @safety
  Scenario Outline: Invalid required data is fatal under either compatibility policy
    Given the bundle contains <problem>
    When I restore under either strict or best-effort policy
    Then validation fails before reconstruction
    And the diagnostic identifies the affected data

    Examples:
      | problem                                  |
      | a missing molecular data file            |
      | corrupt coordinate data                  |
      | cell records with the wrong frame count  |
      | an unsupported bundle format version     |

  @safety
  Scenario: A selected representation depends on excluded data
    Given a selected view contains a representation requiring volumetric data
    When I save that view
    Then saving fails with the affected representation and dependency
    And no apparently complete bundle is published

  @end_to_end
  Scenario: Validate the supported workflow and report actual coverage
    Given a fixture contains multiple molecules, frames, views, and changing periodic cells
    When it is exported, relocated, restored, and switched between views
    Then queried molecular and scene state matches the captured state within documented tolerances
    And visual inspection confirms supported rendering settings
    And the validation report names the tested VMD version and operating system
    And untested target platforms are explicitly marked unverified
