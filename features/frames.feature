@cp3 @changed
Feature: frames

  Scenario: I choose a stride excluding 17 for one molecule
    Given two molecules with different lengths and views requiring frames 10 and 17
    When I choose a stride excluding 17 for one molecule
    Then frame 17 is added once in chronological order with matching coordinates, channels and cell

  Scenario: I choose an invalid range
    Given two molecules with different lengths and views requiring frames 10 and 17
    When I choose an invalid range
    Then the error identifies the molecule before publication
