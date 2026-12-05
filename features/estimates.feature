@cp7 @new
Feature: estimates

  Scenario: I change actions
    Given a destination and selected frames
    When I change actions
    Then write size, existing size, resulting size and free space update in that order with temporary space warnings

  Scenario: I estimate in the console
    Given a destination and selected frames
    When I estimate in the console
    Then no bundle is written
