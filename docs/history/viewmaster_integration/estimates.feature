@cp7 @new
Feature: estimates

  Scenario: I change actions
    Given a destination and selected frames
    When I change actions
    Then the GUI describes what the save will write and its estimated size below the molecule table
    And insufficient space warnings include temporary files

  Scenario: I estimate in the console
    Given a destination and selected frames
    When I estimate in the console
    Then no bundle is written

  @gui
  Scenario: Switch between updating views and exporting molecular data
    Given an associated bundle
    When I change the update choice or bundle directory
    Then frame and topology controls respond before the estimate runs
    And each estimate captures views once without full bundle or automatic PSF validation
    And saving validates the source bundle and automatic PSF compatibility
