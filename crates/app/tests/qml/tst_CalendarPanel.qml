import QtQuick
import QtTest
import Hyperbox
import Hyperbox.Ui
import "../../../ui/tests/support"

// The calendar beside the mail, on the demo calendar (today is Thursday, November 12, 2026, 14:20).
Item {
    id: test
    readonly property bool busy: driver.busy
    property var events: []
    property var created: []
    property int closes: 0
    TestEvent { id: input }

    CalendarPanel {
        id: panel
        width: 272
        height: 780
        onEventRequested: (key, date) => test.events.push([key, date])
        onNewEventRequested: date => test.created.push(date)
        onCloseRequested: test.closes++
    }

    function check(ok, what) { if (!ok) throw Error(what) }
    function find(item, test) {
        if (test(item)) return item
        for (const child of item.children) {
            const found = find(child, test)
            if (found) return found
        }
        return null
    }
    function named(name) { return find(panel, i => i.objectName === name) }
    function click(item) { input.mouseClick(item, item.width / 2, item.height / 2, Qt.LeftButton, Qt.NoModifier, -1) }
    function titles(date) { return panel.rows.filter(r => r.kind === "event" && r.date === date).map(r => r.event.title) }
    function days() { return panel.rows.filter(r => r.kind === "day").map(r => r.date) }

    StepDriver {
        id: driver
        steps: [
            { what: "today's events load", until: () => panel.loaded && panel.busyDays[panel.dayNumber("2026-11-12")] > 0,
              then: () => {
                  check(days()[0] === "2026-11-12", "the list starts today: " + days())
                  check(panel.dayTitle(days()[0]) === "Today" && panel.dayTitle("2026-11-13") === "Tomorrow", "the near days have names")
                  check(panel.dayDate("2026-11-12") === "Thu, Nov 12" && panel.dayDate("2026-11-16") === "Nov 16", "their dates: " + panel.dayDate("2026-11-12"))
                  const today = panel.rows.filter(r => r.kind === "event" && r.date === "2026-11-12").map(r => r.event)
                  const timed = today.filter(e => !e.allDay).map(e => e.startMinute)
                  check(today.length > 3 && timed.every((m, i) => i === 0 || timed[i - 1] <= m), "in the order of the day: " + timed)
                  const now = panel.rows[panel.currentRow]?.event
                  check(now?.title === "Product sync", "the event that runs now: " + now?.title)
                  check(panel.timeText(now) === "1:30 – 2:30 PM · Garden room", "its time: " + panel.timeText(now))
              } },
            { what: "an event's row is on the screen", until: () => !!find(panel, i => i.objectName === "calendarPanelEvent" && i.current),
              then: () => {
                  const row = find(panel, i => i.objectName === "calendarPanelEvent" && i.current)
                  click(row)
                  check(JSON.stringify(events) === JSON.stringify([[row.event.key, "2026-11-12"]]), "a click asks for the event: " + JSON.stringify(events))
                  panel.pageMonth(1)
                  check(panel.monthKey === "2026-12-01" && panel.selectedKey === "2026-11-12", "a page of the month keeps the day")
              } },
            { what: "the next month's dots load", until: () => panel.monthData.startDate === "2026-11-30",
              then: () => {
                  check(days()[0] === "2026-11-12", "the list stays: " + days())
                  panel.pageMonth(-1)
                  const day = find(panel, i => i.dateValue !== undefined && i.visible && panel.keyOf(i.dateValue) === "2026-11-14" && i.currentMonth && i.width > 0)
                  click(day)
              } },
            { what: "a chosen day leads the list", until: () => days()[0] === "2026-11-14",
              then: () => {
                  check(titles("2026-11-14").includes("Brunch with the family"), "its events: " + titles("2026-11-14"))
                  check(panel.currentRow === -1, "nothing is next without today")
                  click(named("calendarPanelNew"))
                  check(created.join() === "2026-11-14", "a new event goes on the chosen day: " + created)
                  const family = [].concat(...panel.accounts.map(a => a.calendars)).find(c => c.name === "Family")
                  panel.hiddenCalendars = [family.key]
              } },
            { what: "a calendar that is off leaves the list", until: () => !titles("2026-11-14").includes("Brunch with the family"),
              then: () => panel.chooseDate(panel.dateOf("2027-03-01")) },
            { what: "a day with no events says so", until: () => days()[0] === "2027-03-01",
              then: () => {
                  check(panel.rows[1].kind === "empty", "the day has an empty line")
                  panel.chooseDate(panel.dateOf(panel.todayKey))
                  check(panel.chosenKey === "", "today follows the clock")
                  click(named("calendarPanelClose"))
                  check(closes === 1, "the panel asks to close")
              } }
        ]
    }
}
