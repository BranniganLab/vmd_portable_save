@cp6 @existing
Feature: destination

  Scenario: I decline replacement or unexpected files are present
    Given an existing bundle
    When I decline replacement or unexpected files are present
    Then nothing is overwritten

  Scenario: I choose a different destination
    Given an existing bundle
    When I choose a different destination
    Then both copies work independently and the successful destination is remembered

  Scenario: I confirm an older format upgrade
    Given an existing bundle
    When I confirm an older format upgrade
    Then only the saved destination is upgraded
