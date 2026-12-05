@cp10 @new
Feature: progress

  Scenario: I request cancellation
    Given a running operation
    When I request cancellation
    Then elapsed time and cancellation are visible until safe cleanup preserves the destination and restores session settings
