import QtQuick
import QtQuick.Layouts
import QtQuick.Templates as T
import Hyperbox
import Hyperbox.Ui

// The calendar beside the mail: a mini month, then the events of the chosen day and of the days
// after it that have some, from every account. Two models read the store: the month's dots follow
// the month on show, the list follows the chosen day, so paging the month keeps the list.
FocusScope {
    id: root
    objectName: "calendarPanel"

    // The calendars turned off in the calendar's sidebar.
    property var hiddenCalendars: []
    signal closeRequested()
    // An event ("e:<id>") on a day of the list, "yyyy-MM-dd".
    signal eventRequested(string key, string date)
    signal newEventRequested(string date)

    // The list looks this many days ahead of the chosen day.
    readonly property int daysAhead: 14
    readonly property bool demoMode: MailService.nowMs > 0
    readonly property int firstDay: demoMode ? 1 : Format.locale.firstDayOfWeek % 7
    readonly property date clock: {
        if (!demoMode) return new Date(Format.clockMs)
        const day = dateOf(agenda.initialDate)
        return new Date(day.getFullYear(), day.getMonth(), day.getDate(), 14, 20)
    }
    // Days as text: the clock ticks each minute, and only a new day reads the store again.
    readonly property string todayKey: keyOf(clock)
    property string chosenKey: ""
    readonly property string selectedKey: chosenKey || todayKey
    // The month a person paged to; the chosen day's month without one.
    property string pagedMonth: ""
    readonly property string monthKey: pagedMonth || selectedKey.slice(0, 7) + "-01"
    property string keyboardKey: selectedKey
    readonly property string gridKey: {
        const first = dateOf(monthKey)
        return keyOf(addDays(first, -((first.getDay() - firstDay + 7) % 7)))
    }
    readonly property string hiddenText: JSON.stringify(hiddenCalendars)

    function keyOf(date) { return Qt.formatDate(date, "yyyy-MM-dd") }
    function dateOf(key) {
        const p = key.split("-").map(Number)
        return new Date(p[0], p[1] - 1, p[2], 12)
    }
    function addDays(date, days) { return new Date(date.getFullYear(), date.getMonth(), date.getDate() + days, 12) }
    function dayNumber(key) { return Math.round(Date.parse(key + "T00:00:00Z") / 86400000) }

    function chooseDate(date) {
        const key = keyOf(date)
        chosenKey = key === todayKey ? "" : key
        pagedMonth = ""
        keyboardKey = key
    }
    function pageMonth(step) {
        const month = dateOf(monthKey)
        pagedMonth = keyOf(new Date(month.getFullYear(), month.getMonth() + step, 1, 12))
        keyboardKey = pagedMonth
    }
    function moveKeyboard(date) {
        keyboardKey = keyOf(date)
        if (keyboardKey.slice(0, 7) !== monthKey.slice(0, 7)) pagedMonth = keyboardKey.slice(0, 7) + "-01"
        month.focusDay(date)
    }

    property bool ready: false
    function loadAgenda() { if (ready) agenda.loadMonth(selectedKey, "", hiddenText) }
    function loadMonth() { if (ready) dots.loadMonth(gridKey, "", hiddenText) }
    onSelectedKeyChanged: loadAgenda()
    onGridKeyChanged: loadMonth()
    onHiddenTextChanged: { loadAgenda(); loadMonth() }
    // The calendar colors are made for the grounds of the theme (CalendarWeekPage).
    readonly property var themeGrounds: [Theme.pageGround, Theme.surface, Theme.surfaceHover, Theme.calOffHours].map(String)
        .concat([Theme.accountColors.slice(4).map(String).join(" ")])
    onThemeGroundsChanged: if (ready) agenda.setTheme(...themeGrounds)
    Component.onCompleted: {
        agenda.setTheme(...themeGrounds)
        ready = true
        loadAgenda()
        loadMonth()
    }
    CalendarWeekModel { id: agenda; onWeekJsonChanged: root.showAgenda() }
    CalendarWeekModel { id: dots }
    Connections {
        target: MailService
        function onAccountsJsonChanged() { root.loadAgenda(); root.loadMonth() }
    }

    readonly property var monthData: JSON.parse(dots.weekJson || "{}")
    readonly property var busyDays: {
        const counts = {}
        if (!monthData.startDate) return counts
        const first = dayNumber(monthData.startDate)
        for (const event of monthData.events)
            for (let day = event.day; day < event.day + event.span; ++day) counts[first + day] = (counts[first + day] ?? 0) + 1
        return counts
    }

    // The agenda on show: the last one that was read, until the next is there.
    property var accounts: []
    property var rows: []
    property bool loaded: false
    readonly property bool hasCalendar: accounts.some(a => a.calendars.length > 0)
    readonly property bool canCreate: accounts.some(a => a.calendars.some(c => c.writable))
    function showAgenda() {
        const data = JSON.parse(agenda.weekJson || "{}")
        if (!data.startDate) return
        const offset = data.startDate === shownStart ? list.contentY - list.originY : 0
        shownStart = data.startDate
        accounts = data.accounts
        rows = rowsOf(data)
        loaded = true
        // A sync that changes one event keeps the place in the list.
        list.contentY = list.originY + Math.max(0, Math.min(offset, list.contentHeight - list.height))
    }
    property string shownStart: ""
    // One flat list: a heading per day, then its events, all-day ones first. The chosen day
    // always shows; a later day only with events.
    function rowsOf(data) {
        const days = Array.from({ length: daysAhead }, () => [])
        for (const event of data.events)
            for (let day = event.day; day < Math.min(daysAhead, event.day + event.span); ++day) days[day].push(event)
        const out = []
        const first = dateOf(data.startDate)
        days.forEach((events, i) => {
            if (events.length === 0 && i > 0) return
            const date = keyOf(addDays(first, i))
            out.push({ kind: "day", date: date })
            if (events.length === 0) out.push({ kind: "empty", date: date })
            events.sort((a, b) => b.allDay - a.allDay || a.startMinute - b.startMinute || a.endMinute - b.endMinute)
            for (const event of events) out.push({ kind: "event", date: date, event: event })
        })
        return out
    }
    readonly property real nowMs: clock.getTime()
    // Today's event that runs now, or the next one.
    readonly property int currentRow: rows.findIndex(r => r.kind === "event" && r.date === todayKey && !r.event.allDay
        && !r.event.cancelled && r.event.response !== "no" && r.event.endMs > nowMs)

    function dayTitle(key) {
        const days = dayNumber(key) - dayNumber(todayKey)
        return days === 0 ? qsTr("Today") : days === 1 ? qsTr("Tomorrow") : Format.locale.dayName(dateOf(key).getDay(), Locale.LongFormat)
    }
    // "Thu, Nov 12" beside Today and Tomorrow; a day named by its weekday has the date alone.
    function dayDate(key) {
        const date = dateOf(key), days = dayNumber(key) - dayNumber(todayKey)
        const text = Format.monthDay(date, key.slice(0, 4) !== todayKey.slice(0, 4))
        return days === 0 || days === 1 ? Format.locale.dayName(date.getDay(), Locale.ShortFormat) + ", " + text : text
    }
    function timeText(event) {
        const time = event.allDay ? qsTr("All day")
            : Format.clockRange(event.startMinute, event.endMinute, demoMode ? "h:mm AP" : "")
        return event.location ? time + " · " + event.location : time
    }

    CalendarPalette { id: eventPalette; accounts: root.accounts }

    readonly property bool island: Theme.islands
    readonly property int islandGap: island ? 6 : 0
    Rectangle { anchors.fill: parent; color: root.island ? Theme.navGround : Theme.surface }
    Rectangle {
        visible: root.island
        anchors { fill: parent; topMargin: root.islandGap; bottomMargin: root.islandGap; rightMargin: root.islandGap }
        radius: Theme.radiusMd
        color: Theme.island
    }
    Rectangle { visible: !root.island; width: 1; height: parent.height; color: Theme.line }

    ColumnLayout {
        anchors {
            fill: parent
            leftMargin: 13; rightMargin: 12 + root.islandGap
            // Windows and Linux: the window buttons sit over this corner.
            topMargin: (WindowFrame.buttonsRoom > 0 ? 48 : 12) + root.islandGap
            bottomMargin: 12 + root.islandGap
        }
        spacing: 2
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 8
            CrossFadeLabel {
                Layout.fillWidth: true
                style: Theme.text.label
                text: Format.locale.toString(root.dateOf(root.monthKey), "MMMM yyyy")
                elide: Text.ElideRight
            }
            IconButton { size: "sm"; text: qsTr("Previous month"); icon.name: "chevron-left"; onClicked: root.pageMonth(-1) }
            IconButton { size: "sm"; text: qsTr("Next month"); icon.name: "chevron-right"; onClicked: root.pageMonth(1) }
            IconButton {
                objectName: "calendarPanelClose"
                size: "sm"; text: qsTr("Hide calendar"); icon.name: "x"
                onClicked: root.closeRequested()
            }
        }
        CalendarMiniMonth {
            id: month
            Layout.fillWidth: true
            month: root.dateOf(root.monthKey)
            today: root.dateOf(root.todayKey)
            firstDay: root.firstDay
            keyboardDate: root.dateOf(root.keyboardKey)
            within: (date, day) => day === root.dayNumber(root.selectedKey)
            busy: (date, day) => root.busyDays[day] ?? 0
            onKeyboardMoved: date => root.moveKeyboard(date)
            onMonthStepped: step => root.pageMonth(step)
            onDateClicked: date => root.chooseDate(date)
        }
        Rectangle { Layout.fillWidth: true; Layout.topMargin: 10; Layout.preferredHeight: 1; color: Theme.line }

        Label {
            visible: agenda.error !== "" || root.loaded && !root.hasCalendar
            Layout.fillWidth: true
            Layout.topMargin: 12; Layout.leftMargin: 8; Layout.rightMargin: 8
            style: Theme.text.labelSm
            color: Theme.fgMuted
            wrapMode: Text.WordWrap
            text: agenda.error !== "" ? qsTr("Hyperbox could not read the calendar.")
                : qsTr("No calendar is connected. Open Calendar to connect one.")
        }
        ListView {
            id: list
            objectName: "calendarPanelList"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            visible: root.hasCalendar && agenda.error === ""
            model: root.rows
            spacing: 2
            WheelScroller { flickable: list }
            delegate: Loader {
                id: row
                required property var modelData
                required property int index
                width: list.width
                sourceComponent: modelData.kind === "day" ? dayRow : modelData.kind === "empty" ? emptyRow : eventRow
                Component {
                    id: dayRow
                    Item {
                        implicitHeight: heading.implicitHeight + 16
                        RowLayout {
                            id: heading
                            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 8; rightMargin: 8; bottomMargin: 4 }
                            Label {
                                Layout.fillWidth: true
                                style: Theme.text.label
                                elide: Text.ElideRight
                                text: root.dayTitle(row.modelData.date)
                                Accessible.role: Accessible.Heading
                            }
                            Label {
                                style: Theme.text.labelSm
                                color: Theme.fgMuted
                                text: root.dayDate(row.modelData.date)
                            }
                        }
                    }
                }
                Component {
                    id: emptyRow
                    Label { leftPadding: 8; bottomPadding: 4; style: Theme.text.labelSm; color: Theme.fgMuted; text: qsTr("No events") }
                }
                Component {
                    id: eventRow
                    T.AbstractButton {
                        id: button
                        readonly property var event: row.modelData.event
                        readonly property var colors: eventPalette.eventColors(event.tone, event.shade, event.calendarKey)
                        readonly property bool current: row.index === root.currentRow
                        readonly property bool declined: event.cancelled || event.response === "no"
                        readonly property bool past: event.allDay ? row.modelData.date < root.todayKey : event.endMs <= root.nowMs
                        objectName: "calendarPanelEvent"
                        implicitHeight: line.implicitHeight + 12
                        hoverEnabled: true
                        focusPolicy: Qt.StrongFocus
                        text: event.title || qsTr("(No title)")
                        Accessible.name: text + ", " + root.timeText(event) + ", " + root.dayTitle(row.modelData.date)
                        onClicked: root.eventRequested(event.key, row.modelData.date)
                        Keys.onReturnPressed: click()
                        Keys.onEnterPressed: click()
                        background: Rectangle {
                            radius: Theme.radiusMd
                            color: button.down ? Theme.surfacePressed : button.current ? Theme.surfaceSelected
                                : button.hovered ? Theme.surfaceHover : "transparent"
                            FocusRing { visible: button.visualFocus; radius: parent.radius }
                        }
                        contentItem: Item {
                            RowLayout {
                                id: line
                                anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 8; rightMargin: 8 }
                                spacing: 9
                                Rectangle { Layout.preferredWidth: 3; Layout.fillHeight: true; radius: 2; color: button.colors.bar }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 0
                                    Label {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        style: Theme.text.label
                                        color: button.past || button.declined ? Theme.fgMuted : Theme.fg
                                        font.strikeout: button.declined
                                        text: button.text
                                    }
                                    Label {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        style: Theme.text.labelSm
                                        color: Theme.fgMuted
                                        text: root.timeText(button.event)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        Item { visible: !list.visible; Layout.fillHeight: true }
        Button {
            objectName: "calendarPanelNew"
            visible: root.canCreate
            Layout.fillWidth: true
            Layout.topMargin: 8
            text: qsTr("New event")
            icon.name: "plus"
            onClicked: root.newEventRequested(root.selectedKey)
        }
    }
}
