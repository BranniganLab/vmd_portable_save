@cp12 @new
Feature: preferences

  Scenario: I reopen the dialog
    Given previous settings and changed molecules
    When I reopen the dialog
    Then valid preferences survive and new rows use defaults

  Scenario: I reset the save options for the selected source
    Given remembered settings for more than one bundle
    When I reset the Save Bundle dialog
    Then the selected source returns to defaults and other bundles keep their preferences

  Scenario: I load another scene
    Given remembered save settings
    When I successfully load a scene
    Then remembered save preferences are cleared
