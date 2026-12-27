import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// Run by crates/app/tests/qml.rs. A person who imported their own Google app: the chooser's Gmail
// button opens the Google sign-in, not the app password page, which stays a quiet link.
Item {
    id: test
    readonly property bool busy: driver.busy

    function check(ok, what) {
        if (!ok) console.error("FAIL: " + what)
    }
    function click(item) {
        check(item && item.visible && item.enabled, "clickable: " + (item ? item.text : "null"))
        if (item) events.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1)
    }

    TestEvent { id: events }

    AddAccount {
        id: flow
        anchors.fill: parent
        firstRun: false
        ownProject: "hyperbox-me-48213"
        openUrl: url => {}
    }

    StepDriver {
        id: driver
        timeout: 3000
        steps: [
            { what: "the chooser offers the Google sign-in", until: () => flow.settled && flow.step === "welcome",
              then: () => {
                  check(flow.googleSignIn && flow.refusedBy === "none", "the own app turns the sign-in on")
                  check(flow.googleButton.text === "Continue with Google", "the Gmail button, got " + flow.googleButton.text)
                  click(flow.googleButton)
              } },
            { what: "the Google sign-in, with the app password as a link", until: () => flow.settled && flow.step === "gmail",
              then: () => {
                  check(flow.primaryButton.text === "Continue with Google", "the primary, got " + flow.primaryButton.text)
                  check(flow.shownLinks.map(l => l.key).join(",") === "password", "the app password link")
              } }
        ]
    }
}
