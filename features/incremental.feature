@cp6 @new
Feature: incremental

  Scenario: I reuse existing molecules and save the ligand
    Given an associated bundle and a new ligand
    When I reuse existing molecules and save the ligand
    Then unchanged trajectories keep their contents and only the ligand needs export

  Scenario: I retain an unloaded molecule
    Given an associated bundle and a new ligand
    When I retain an unloaded molecule
    Then surviving views preserve its state and new views hide it

  Scenario: I confirm removal
    Given an associated bundle and a new ligand
    When I confirm removal
    Then affected views are identified and empty views survive with warnings

  Scenario: a required frame is missing
    Given an associated bundle and a new ligand
    When a required frame is missing
    Then rewriting requires my decision

  Scenario: A reused trajectory is reindexed while saving
    When frames are deleted and replaced before publication
    Then saving aborts and the old frame mapping remains invalid for reuse

  Scenario: Retained views depend on removed materials and nested selection macros
    Given an unloaded molecule uses custom materials and selection macros
    When I retain it after removing those definitions from VMD
    Then its saved representations and graphics still work on reload
    And conflicting definitions prevent replacement of the original bundle
