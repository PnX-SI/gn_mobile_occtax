import XCTest

final class FieldTrip: XCTestCase {
    @MainActor func testOfflineSurvey() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OCCTAX_TEST"] = "fresh"
        app.launch()
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            self.add(attachment)
        }
        func tap(_ key: String) {
            let button = app.buttons[key]
            XCTAssertTrue(button.waitForExistence(timeout: 8), key)
            button.tap()
        }
        capture("Accueil")
        tap("Nouveau relevé")
        tap("Pointer ici")
        capture("Pointage")
        tap("next")
        capture("Observateurs")
        tap("next")
        func add(_ name: String) {
            let row = app.staticTexts[name].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 6), name)
            row.tap()
            capture("Taxons")
            tap("next")
            capture("Informations")
            tap("next")
            XCTAssertTrue(app.buttons["saveCount"].waitForExistence(timeout: 5))
            capture("Dénombrement")
            tap("saveCount")
            tap("next")
        }
        add("Coccinella septempunctata")
        tap("Ajouter un taxon")
        add("Lynx lynx")
        capture("Bilan")
        tap("next")
        XCTAssertTrue(app.staticTexts["Terminé"].waitForExistence(timeout: 5))
        app.terminate()
        app.launchEnvironment["OCCTAX_TEST"] = "resume"
        app.launch()
        XCTAssertTrue(app.staticTexts["Terminé"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["2 taxons"].exists)
        capture("Relevé après redémarrage")
    }
    @MainActor func testLaunchAndPreferences() {
        let app = XCUIApplication()
        app.launchEnvironment["OCCTAX_TEST"] = "fresh"
        app.launch()
        app.buttons["Menu"].tap()
        app.buttons["Paramètres"].tap()
        app.swipeUp()
        let zoom = app.switches["Afficher le zoom"].firstMatch
        XCTAssertTrue(zoom.waitForExistence(timeout: 6))
        let initial = zoom.value as? String
        zoom.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertNotEqual(initial, zoom.value as? String)
    }
}
