@cp11 @new
Feature: menu

  Scenario: I reopen it and source again
    Given ViewMaster opens before or after sourcing the tool
    When I reopen it and source again
    Then File contains exactly one Load Bundle and Save Bundle pair and native autosave is unchanged
