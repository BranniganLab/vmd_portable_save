@cp12 @changed
Feature: Saving views

  Scenario: Save all views from ViewMaster
    Given two ordered saved views and a rotated live scene
    When I choose Save Bundle
    Then the bundle opens at the live rotation
    And both editable views retain their notes and order
    And the opening display has a bundle preview thumbnail and adds no editable ViewMaster entry

  Scenario: Save only the live display
    Given no saved ViewMaster views
    When I choose Save Bundle
    Then the bundle opens at the live display with an empty ViewMaster list

  Scenario: Select individual views in the console
    Given two saved views
    When I use portable_save -views with one saved view ID
    Then only that view is exported
