@cp9 @new
Feature: restore

  Scenario: I request ViewMaster restoration
    Given an empty graphical session
    When I request ViewMaster restoration
    Then all saved entries are editable, ordered and share loaded molecules without duplicating the live view or triggering autosave

  Scenario: I request restoration in a nonempty session
    Given an empty graphical session
    When I request restoration in a nonempty session
    Then the session is unchanged

  Scenario: I use ordinary console loading
    Given an empty graphical session
    When I use ordinary console loading
    Then no ViewMaster entries are created
