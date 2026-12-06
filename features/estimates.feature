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

  @gui
  Scenario: Switch between updating views and exporting molecular data
    Given an associated bundle
    When I change the update choice or bundle directory
    Then frame and topology controls respond before the estimate runs
    And each estimate captures views once without validating molecular files
    And saving still validates the source bundle
