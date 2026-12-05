@cp12 @new
Feature: preferences

  Scenario: I reopen the dialog
    Given previous settings and changed molecules
    When I reopen the dialog
    Then valid preferences survive and new rows use defaults

  Scenario: I reset or load another scene
    Given previous settings and changed molecules
    When I reset or load another scene
    Then unrelated preferences disappear
