@cp14 @new
Feature: installation

  Scenario: I install a standard copy twice from the GUI or terminal
    Given a customized startup file
    When I install a standard copy twice from the GUI or terminal
    Then one registration survives restart and the original commands are backed up and preserved

  Scenario: I switch to developer mode and remove the checkout
    Given a customized startup file
    When I switch to developer mode and remove the checkout
    Then startup warns and continues

  Scenario: I uninstall
    Given a customized startup file
    When I uninstall
    Then only managed content is removed
