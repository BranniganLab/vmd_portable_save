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

  Scenario: Another process replaces the bundle during reconstruction
    When the source changes after preflight
    Then integrated and standalone loads fail and discard partial results

  Scenario: Loaded frames are reindexed during ViewMaster restoration
    When a deletion and append leave the same frame count
    Then reconstruction rolls back molecules and editable views before registration
