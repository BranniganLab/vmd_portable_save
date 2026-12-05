@cp8 @new
Feature: thumbnails

  Scenario: I preview then restore
    Given stored, absent and damaged thumbnails
    When I preview then restore
    Then valid images are reused and missing images regenerated or replaced by placeholders with warnings
