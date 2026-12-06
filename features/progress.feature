@cp10 @new
Feature: progress

  Scenario: I request cancellation
    Given a running operation
    When I request cancellation
    Then elapsed time and cancellation are visible until safe cleanup preserves the destination and restores session settings

  Scenario: A load fails after importing selection macros
    When reconstruction fails
    Then original macros are restored and newly imported macros are removed

  Scenario: An existing molecule disappears during loading
    When the previous top molecule is deleted during reconstruction
    Then cleanup reports the missing molecule without masking the load outcome
