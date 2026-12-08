@cp2 @new
Feature: metadata

  Scenario: I save and preview
    Given a title and multiline description
    When I save and preview
    Then metadata round trips separately from notes and can be cleared

  @gui
  Scenario: Edit one optional note for the scene
    Given an existing bundle with a title and description
    When I open Save Bundle
    Then both appear in the Note field
    When I edit the note and save the bundle
    Then Load Bundle previews the edited note
