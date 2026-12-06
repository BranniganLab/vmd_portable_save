@cp4 @changed
Feature: topology

  Scenario: I save with defaults
    Given unique, ambiguous and absent topology candidates
    When I save with defaults
    Then only unique readable candidates are included and ambiguity is reported

  Scenario: I override one molecule or disable detection
    Given unique, ambiguous and absent topology candidates
    When I override one molecule or disable detection
    Then explicit choices take precedence
