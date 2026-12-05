@cp2 @new
Feature: metadata

  Scenario: I save and preview
    Given a title and multiline description
    When I save and preview
    Then metadata round trips separately from notes and can be cleared
