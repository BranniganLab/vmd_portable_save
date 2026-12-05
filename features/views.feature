@cp12 @changed
Feature: views

  Scenario: I save with defaults
    Given two ordered saved views and a rotated live scene
    When I save with defaults
    Then the live scene opens first and both notes and views survive in order

  Scenario: I exclude the current view
    Given two ordered saved views and a rotated live scene
    When I exclude the current view
    Then the first saved view opens and an empty selection is refused
