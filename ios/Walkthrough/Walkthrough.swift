import XCTest

@MainActor
final class Walkthrough: XCTestCase {
  let app = XCUIApplication()

  func launch(_ scenario: String = "-sample") {
    continueAfterFailure = false
    app.launchArguments = ["-fixtures", "-cleanSamples", scenario]
    app.launch()
  }

  @discardableResult func find(_ label: String) -> XCUIElement {
    let element = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS[c] %@", label)).firstMatch
    XCTAssertTrue(element.waitForExistence(timeout: 10), label)
    return element
  }

  func capture(_ name: String) {
    let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  func testLive() {
    launch()
    let net = find("Synthetic Evening Net")
    capture("nets")
    net.tap()
    find("You’re next")
    find("Björn")
    capture("live")
    app.buttons["Chat"].tap()
    find("Listening from Singapore")
    capture("chat")
    app.buttons["Monitors"].tap()
    find("ZZ7GGG")
    capture("monitors")
    app.buttons["Check-ins"].tap()
    find("Björn").tap()
    let log = find("Log contact")
    capture("station")
    log.tap()
    find("Possible duplicate")
    capture("editor")
    app.buttons["Save"].tap()
    find("Save anyway").tap()
    XCTAssertTrue(app.buttons["Log contact"].waitForExistence(timeout: 5))
    app.buttons["Log"].tap()
    find("ZZ2BBB").tap()
    app.swipeUp()
    app.buttons["Delete contact"].tap()
    app.buttons["Delete"].tap()
    find("Contact log")
  }

  func testPersonal() {
    launch()
    app.buttons["Log"].tap()
    let contact = find("ZZ2BBB")
    capture("log")
    contact.tap()
    find("Edit contact")
    app.buttons["Cancel"].tap()
    app.buttons["Add contact"].tap()
    find("New contact")
    app.buttons["Cancel"].tap()
    app.buttons["Settings"].tap()
    find("My station")
    capture("settings")
    find("System messages").tap()
    find("Maintenance Sunday")
    capture("notices")
    app.buttons["History"].tap()
    find("Last 7 days").tap()
    find("History range")
    app.buttons["Cancel"].tap()
    find("Synthetic Morning Net").tap()
    find("Björn")
    capture("history")
  }

  func testExport() {
    launch()
    app.buttons["Log"].tap()
    app.buttons["Export ADIF"].tap()
    find("Contacts")
    capture("share")
  }

  func testFilters() {
    launch()
    find("Synthetic Evening Net")
    app.buttons.matching(identifier: "Add favourite").element(boundBy: 1).tap()
    XCTAssertLessThan(find("Six Metre").frame.minY, find("Evening Net").frame.minY)
    app.buttons["Band"].tap()
    app.buttons["40m"].tap()
    find("Clear band filter")
    XCTAssertFalse(
      app.buttons.matching(NSPredicate(format: "label CONTAINS 'Evening Net'")).firstMatch.exists)
    find("Clear band filter").tap()
    let search = app.textFields["Search nets"]
    search.tap()
    search.typeText("Practice")
    find("CW Practice")
    XCTAssertFalse(
      app.buttons.matching(NSPredicate(format: "label CONTAINS 'Evening Net'")).firstMatch.exists)
  }

  func testStates() {
    for (name, label) in [
      ("empty", "No active nets"), ("offline", "Offline"), ("limited", "Rate limit"),
      ("captcha", "human verification"), ("stale", "Stale data"), ("loading", "Loading"),
      ("closed", "This net has closed"), ("up", "You’re up"),
    ] {
      launch("-" + name)
      if name == "closed" || name == "up" { find("Synthetic Evening Net").tap() }
      find(label)
      capture(name)
      app.terminate()
    }
  }
}
