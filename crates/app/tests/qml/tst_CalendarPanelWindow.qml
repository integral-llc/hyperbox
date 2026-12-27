import QtQuick
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// The calendar panel in the app window: it shows beside the mail where there is room, its button
// and its X show and hide it, and an event opens in Calendar.
Item {
    id: test
    readonly property bool busy: driver.busy
    property var main
    property var shell
    property var opened: null
    // The least window: the panel beside the widest sidebar, the list and the reader.
    readonly property int roomFor: 272 + Theme.railWidth + Theme.sidebarWidthMax + Theme.listWidthMin + Theme.readerWidthMin

    Component { id: windowComponent; Main {} }
    Component.onCompleted: main = windowComponent.createObject(test)
    onBusyChanged: if (!busy) main.destroy()
    function check(ok, what) { if (!ok) throw Error(what) }
    function find(item, test) {
        if (!item) return null
        if (test(item)) return item
        for (const child of item.children) {
            const found = find(child, test)
            if (found) return found
        }
        return null
    }
    function named(name) { return find(main.contentItem, i => i.objectName === name) }
    readonly property var panel: () => named("calendarPanelLoader")

    StepDriver {
        id: driver
        interval: 30
        timeout: 6000
        windows: [test.main]
        steps: [
            { what: "the app window shows its mailbox",
              until: () => (shell = find(main.contentItem, i => !!i.item?.compose)?.item)?.mailboxChosen && main.visible,
              then: () => main.width = roomFor - 1 },
            { what: "a window one pixel too narrow has no panel and no button", until: () => main.width === roomFor - 1,
              then: () => {
                  check(panel().dockWidth === 0 && !panel().item, "no panel")
                  check(!named("calendarPanelButton").visible, "no button")
                  check(shell.docked, "the sidebar stays docked")
                  main.width = roomFor
              } },
            { what: "a wide window shows it beside the mail", until: () => !!panel().item?.loaded,
              then: () => {
                  check(panel().dockWidth === 272, "its width: " + panel().dockWidth)
                  check(shell.mapToItem(null, shell.width, 0).x === main.width - 272, "the mail ends where it starts")
                  panel().item.closeRequested()
              } },
            { what: "its X hides it", until: () => panel().dockWidth === 0 && !panel().item,
              then: () => {
                  check(shell.mapToItem(null, shell.width, 0).x === main.width, "the mail has the width back")
                  named("calendarPanelButton").clicked()
              } },
            { what: "the button brings it back", until: () => panel().item?.loaded && panel().item.currentRow >= 0,
              then: () => {
                  const row = panel().item.rows[panel().item.currentRow]
                  opened = row.event
                  panel().item.eventRequested(row.event.key, row.date)
              } },
            { what: "an event opens its card in Calendar",
              until: () => main.displayingCalendar && named("calendarWeekPage")?.eventCard,
              then: () => {
                  check(named("calendarWeekPage").eventCard.event?.key === opened.key || named("calendarWeekPage").selectedKey === opened.key, "the same event")
                  check(!panel().enabled, "the panel takes no input under Calendar")
                  main.requestWorkspace(false)
              } },
            { what: "back to the mail", until: () => !main.displayingCalendar,
              then: () => panel().item.newEventRequested("2026-11-14") },
            { what: "a new event starts on the asked day",
              until: () => main.displayingCalendar && named("calendarWeekPage")?.creating,
              then: () => {
                  const page = named("calendarWeekPage")
                  check(Qt.formatDate(page.draftDay, "yyyy-MM-dd") === "2026-11-14", "its day: " + page.draftDay)
                  page.dismissDraft()
              } },
            { what: "the form closes", until: () => !named("calendarWeekPage").creating }
        ]
    }
}
