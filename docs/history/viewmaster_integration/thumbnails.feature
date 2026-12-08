@cp8 @new
Feature: thumbnails

  Scenario Outline: Preview a bundle thumbnail
    Given a bundle with a <thumbnail> thumbnail
    When I preview the bundle
    Then the preview shows <result>

    Examples:
      | thumbnail | result           |
      | readable  | the stored image |
      | missing   | no image         |
      | damaged   | no image         |

  Scenario: Restore an editable view with a readable thumbnail
    Given a saved view with a readable thumbnail
    When I restore the view for editing
    Then ViewMaster reuses the stored image

  Scenario Outline: Restore an editable view without a readable thumbnail
    Given a saved view with a <thumbnail> thumbnail
    When I restore the view for editing
    Then ViewMaster attempts to capture a screenshot
    And ViewMaster uses the screenshot if capture succeeds
    And ViewMaster shows a placeholder and reports a warning if capture fails

    Examples:
      | thumbnail |
      | missing   |
      | damaged   |
