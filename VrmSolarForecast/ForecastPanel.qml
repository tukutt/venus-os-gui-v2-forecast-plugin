/*
** ForecastPanel — 7-day solar forecast viewer with today's actuals overlay.
**
** Two HTTP calls to vrmapi.victronenergy.com:
**   * /stats?type=forecast&interval=hours        — full 7 days (refresh 30 min)
**   * /stats?type=kwh&interval=hours             — today's actuals  (refresh 5 min)
**
** UI:
**   - tabs for J..J+(dayCount-1)
**   - hourly bar chart for the selected day
**       - forecast bar (green, translucent, wide)
**       - actual bar  (amber, opaque, narrow, overlaid) — today only
**   - totals: forecast for the day, plus actual cumulative for today
*/

import QtQuick
import QtQuick.Layouts
import Victron.VenusOS

Rectangle {
	id: root

	property string vrmToken: ""
	property string vrmInstallationId: ""

	// Tabs cover [dayOffsetStart, dayOffsetEnd] inclusive, where 0 = today.
	// Yesterday is included so the user can see the previous day's actuals.
	readonly property int dayOffsetStart: -1
	readonly property int dayOffsetEnd: 6
	readonly property int dayCount: dayOffsetEnd - dayOffsetStart + 1
	// Index inside days[] that corresponds to today (offset 0).
	readonly property int todayIndex: -dayOffsetStart

	// Raw VRM series ([ts_ms, Wh] pairs).
	property var forecastSeries: []
	property var actualSeries: []

	// --- Irradiance (SolarSense / Meteorological sensor) --------------------
	// Top-level view: "energy" (forecast vs actual, per day) or "irradiance"
	// (today's W/m² min/max/avg per hour from the SolarSense 750).
	property string viewMode: "energy"
	// VE.Bus instance of the meteorological sensor on this install. The token
	// and installation id are deploy-specific anyway, so hardcoding the
	// instance here is consistent; bump it if VRM ever renumbers the sensor.
	readonly property int meteoInstance: 40
	// Raw irradiance series ([ts_SECONDS, W/m²] pairs — note: seconds, unlike
	// the forecast/kwh stats above which are in milliseconds).
	property var irradianceSeries: []
	// Per-hour buckets: 24 entries, each {min, max, avg} or null (no datum).
	property var irradByHour: []

	// Computed per-day buckets, rebuilt when raw series change.
	property var days: []
	// Default tab = today, not yesterday.
	property int selectedDay: todayIndex

	property string lastUpdate: "—"
	property string statusMessage: "Loading…"

	color: "#1e1e22"
	radius: 8
	border.color: "#2c2c32"
	border.width: 1

	// =========================================================================
	// Fetching
	// =========================================================================

	function _hasCreds() {
		return root.vrmToken && root.vrmToken.indexOf("@VRM_") !== 0
			&& root.vrmInstallationId && root.vrmInstallationId.indexOf("@VRM_") !== 0
	}

	function _startOfTodayEpoch() {
		var d = new Date()
		d.setHours(0, 0, 0, 0)
		return Math.floor(d.getTime() / 1000)
	}

	function _vrmGet(url, onOk, onErr) {
		var xhr = new XMLHttpRequest()
		xhr.open("GET", url)
		xhr.setRequestHeader("X-Authorization", "Token " + root.vrmToken)
		xhr.onreadystatechange = function () {
			if (xhr.readyState !== XMLHttpRequest.DONE)
				return
			if (xhr.status !== 200) {
				onErr("HTTP " + xhr.status + " — " + xhr.statusText)
				return
			}
			try { onOk(JSON.parse(xhr.responseText)) }
			catch (e) { onErr("Parse: " + e) }
		}
		xhr.send()
	}

	function fetchForecast() {
		if (!_hasCreds()) {
			//% "VRM token or installation ID missing"
			root.statusMessage = qsTrId("vrmsolarforecast_error_credentials_missing")
			return
		}
		// Forecast only exists from today onward — past days are filled with
		// actuals instead. We still query (dayOffsetEnd + 1) full days here.
		var start = _startOfTodayEpoch()
		var end = start + (root.dayOffsetEnd + 1) * 86400
		var url = "https://vrmapi.victronenergy.com/v2/installations/"
				+ root.vrmInstallationId
				+ "/stats?type=forecast&interval=hours&start=" + start + "&end=" + end

		_vrmGet(url, function (data) {
			var rec = (data && data.records) || {}
			root.forecastSeries = rec.solar_yield_forecast || []
			root.lastUpdate = Qt.formatDateTime(new Date(), "HH:mm:ss")
			_rebuildDays()
			// Only clear our own previous forecast error — don't stomp on an
			// error left by fetchActual, which races with this callback.
			if (root.statusMessage.indexOf("forecast:") === 0) root.statusMessage = ""
		}, function (err) {
			root.statusMessage = "forecast: " + err
		})
	}

	function fetchActual() {
		if (!_hasCreds()) return   // fetchForecast already surfaces the issue
		// Pull actuals from the earliest displayed day (yesterday by default)
		// up to now, so the Yesterday tab can show a full day.
		var start = _startOfTodayEpoch() + root.dayOffsetStart * 86400
		var now = Math.floor(Date.now() / 1000)
		var url = "https://vrmapi.victronenergy.com/v2/installations/"
				+ root.vrmInstallationId
				+ "/stats?type=kwh&interval=hours&start=" + start + "&end=" + now

		_vrmGet(url, function (data) {
			var rec = (data && data.records) || {}
			// VRM `type=kwh` returns energy-flow short codes:
			//   Pc = PV → Consumption,  Pb = PV → Battery,  Pg = PV → Grid (export)
			// Solar yield per hour = Pc + Pb + Pg.
			var series = _mergeSumByTimestamp(rec, ["Pc", "Pb", "Pg"])
			if (series.length === 0) {
				var keys = []
				for (var k in rec) keys.push(k)
				root.statusMessage = "actual: unexpected keys (" + keys.slice(0, 8).join(",") + ")"
				root.actualSeries = []
				_rebuildDays()
				return
			}
			root.actualSeries = series
			_rebuildDays()
			// Clear our own previous error, but not a forecast error.
			if (root.statusMessage.indexOf("actual") === 0) root.statusMessage = ""
		}, function (err) {
			root.statusMessage = "actual: " + err
		})
	}

	function fetchIrradiance() {
		if (!_hasCreds()) return   // fetchForecast already surfaces the issue
		var start = _startOfTodayEpoch()
		var now = Math.floor(Date.now() / 1000)
		// widgets/Graph returns RAW logged points (1–5 min cadence) for a single
		// attribute, from which we compute a true per-hour min/max/avg. msI =
		// Solar Irradiance (idDataAttribute 536). attributeCodes[] is URL-encoded.
		var url = "https://vrmapi.victronenergy.com/v2/installations/"
				+ root.vrmInstallationId
				+ "/widgets/Graph?attributeCodes%5B%5D=msI&instance=" + root.meteoInstance
				+ "&start=" + start + "&end=" + now

		_vrmGet(url, function (data) {
			var rec = (data && data.records) || {}
			var dataObj = rec.data || {}
			// Key is the idDataAttribute (536 for msI). Fall back to the first
			// array present in case VRM keys it differently.
			var series = dataObj["536"]
			if (!Array.isArray(series)) {
				for (var k in dataObj) {
					if (Array.isArray(dataObj[k])) { series = dataObj[k]; break }
				}
			}
			root.irradianceSeries = Array.isArray(series) ? series : []
			root.lastUpdate = Qt.formatDateTime(new Date(), "HH:mm:ss")
			_rebuildIrradiance()
			if (root.statusMessage.indexOf("irradiance:") === 0) root.statusMessage = ""
		}, function (err) {
			root.statusMessage = "irradiance: " + err
		})
	}

	// Bucket the raw [ts_seconds, W/m²] series into 24 hourly {min,max,avg}.
	function _rebuildIrradiance() {
		var acc = []
		for (var h = 0; h < 24; ++h) acc.push({ min: 0, max: 0, sum: 0, n: 0 })

		for (var i = 0; i < root.irradianceSeries.length; ++i) {
			var pt = root.irradianceSeries[i]
			if (!Array.isArray(pt) || pt.length < 2) continue
			var v = pt[1]
			if (typeof v !== "number" || isNaN(v)) continue
			// Timestamps are in SECONDS here (×1000 for the Date ctor).
			var hr = new Date(pt[0] * 1000).getHours()
			var b = acc[hr]
			if (b.n === 0) { b.min = v; b.max = v }
			else { if (v < b.min) b.min = v; if (v > b.max) b.max = v }
			b.sum += v
			b.n += 1
		}

		var out = []
		for (h = 0; h < 24; ++h) {
			var a = acc[h]
			out.push(a.n > 0 ? { "min": a.min, "max": a.max, "avg": a.sum / a.n } : null)
		}
		root.irradByHour = out
	}

	// Peak hourly max across the day — used to scale the irradiance Y axis.
	function _irrDayMax() {
		var m = 0
		for (var h = 0; h < root.irradByHour.length; ++h) {
			var b = root.irradByHour[h]
			if (b && b.max > m) m = b.max
		}
		return m
	}

	// Mean of the hourly averages over hours that have data (daylight).
	function _irrDayAvg() {
		var sum = 0, n = 0
		for (var h = 0; h < root.irradByHour.length; ++h) {
			var b = root.irradByHour[h]
			if (b) { sum += b.avg; n += 1 }
		}
		return n > 0 ? sum / n : 0
	}

	// "Nice" upper bound for the irradiance axis: round up to the next 100 W/m².
	function _niceMaxIrr(raw) {
		if (raw <= 0) return 100
		return Math.ceil(raw / 100) * 100
	}

	function _fmtIrr(v) {
		if (v === null || v === undefined) return "—"
		return Math.round(v) + " W/m²"
	}

	// =========================================================================
	// Bucketing — convert raw [ts, Wh] arrays into per-day, per-hour structure
	// =========================================================================

	function _newArr24(fill) {
		var a = []
		for (var i = 0; i < 24; ++i) a.push(fill)
		return a
	}

	// Merge multiple [[ts_ms, value], ...] series into a single series where
	// values at the same timestamp are summed. Used to reconstruct total PV
	// production from the energy-flow components (Pc + Pb + Pg).
	//
	// VRM gotcha: `type=forecast` returns Wh per hour, while `type=kwh` returns
	// kWh per hour. Our buckets, totals and Y axis all assume Wh, so we
	// up-convert kWh → Wh here to keep both data sources homogeneous.
	function _mergeSumByTimestamp(rec, keys) {
		var byTs = {}
		for (var k = 0; k < keys.length; ++k) {
			var s = rec[keys[k]]
			if (!Array.isArray(s)) continue
			for (var i = 0; i < s.length; ++i) {
				var pt = s[i]
				if (!Array.isArray(pt) || pt.length < 2) continue
				var v = pt[1]
				if (typeof v !== "number" || isNaN(v)) continue
				byTs[pt[0]] = (byTs[pt[0]] || 0) + v
			}
		}
		var out = []
		for (var ts in byTs) out.push([Number(ts), byTs[ts] * 1000])   // kWh → Wh
		out.sort(function (a, b) { return a[0] - b[0] })
		return out
	}

	function _dayShortName(weekday) {
		// Translated short weekday names. We can't rely on Qt.locale() here:
		// it tracks the system locale, not the language picked in Venus' GUI
		// (which only loads a .qm catalog), so day-2..day-6 would stay English.
		switch (weekday) {
		//% "Sun"
		case 0: return qsTrId("vrmsolarforecast_day_short_sun")
		//% "Mon"
		case 1: return qsTrId("vrmsolarforecast_day_short_mon")
		//% "Tue"
		case 2: return qsTrId("vrmsolarforecast_day_short_tue")
		//% "Wed"
		case 3: return qsTrId("vrmsolarforecast_day_short_wed")
		//% "Thu"
		case 4: return qsTrId("vrmsolarforecast_day_short_thu")
		//% "Fri"
		case 5: return qsTrId("vrmsolarforecast_day_short_fri")
		//% "Sat"
		case 6: return qsTrId("vrmsolarforecast_day_short_sat")
		}
		return ""
	}

	function _dayLabel(d, offset) {
		//% "Yesterday"
		if (offset === -1) return qsTrId("vrmsolarforecast_day_yesterday")
		//% "Today"
		if (offset === 0)  return qsTrId("vrmsolarforecast_day_today")
		//% "Tomorrow"
		if (offset === 1)  return qsTrId("vrmsolarforecast_day_tomorrow")
		return _dayShortName(d.getDay()) + " " + d.getDate()
	}

	function _rebuildDays() {
		var startMs = _startOfTodayEpoch() * 1000   // ms of today 00:00
		var dayMs = 86400 * 1000

		var buckets = []
		for (var offset = root.dayOffsetStart; offset <= root.dayOffsetEnd; ++offset) {
			var dayDate = new Date(startMs + offset * dayMs)
			var isPast  = offset < 0
			var isToday = offset === 0
			// Actuals are available for past days and today; future days have none.
			var hasActuals = isPast || isToday
			buckets.push({
				"offset": offset,
				"label": _dayLabel(dayDate, offset),
				"forecastByHour": _newArr24(0),
				"realByHour":   hasActuals ? _newArr24(-1) : null,   // -1 = no datum yet
				"totalForecastWh": isPast ? null : 0,                // no forecast for past
				"totalRealWh":   hasActuals ? 0 : null,
				"isToday": isToday,
				"isPast":  isPast
			})
		}

		// Forecast: bucket[idx] where idx is relative to dayOffsetStart.
		for (var i = 0; i < root.forecastSeries.length; ++i) {
			var pt = root.forecastSeries[i]
			if (!Array.isArray(pt) || pt.length < 2) continue
			var v = pt[1]
			if (typeof v !== "number" || isNaN(v)) continue
			var idx = Math.floor((pt[0] - startMs) / dayMs) - root.dayOffsetStart
			if (idx < 0 || idx >= root.dayCount) continue
			if (buckets[idx].isPast) continue   // ignore stray "forecast" in the past
			var h = new Date(pt[0]).getHours()
			buckets[idx].forecastByHour[h] += v
			buckets[idx].totalForecastWh += v
		}

		// Actuals: same indexing; only buckets with realByHour != null accept data.
		for (var j = 0; j < root.actualSeries.length; ++j) {
			var pt2 = root.actualSeries[j]
			if (!Array.isArray(pt2) || pt2.length < 2) continue
			var v2 = pt2[1]
			if (typeof v2 !== "number" || isNaN(v2)) continue
			var idx2 = Math.floor((pt2[0] - startMs) / dayMs) - root.dayOffsetStart
			if (idx2 < 0 || idx2 >= root.dayCount) continue
			if (buckets[idx2].realByHour === null) continue   // future day, skip
			var h2 = new Date(pt2[0]).getHours()
			if (buckets[idx2].realByHour[h2] < 0) buckets[idx2].realByHour[h2] = 0
			buckets[idx2].realByHour[h2] += v2
			buckets[idx2].totalRealWh += v2
		}

		root.days = buckets
	}

	function _currentDay() {
		return (root.days.length > root.selectedDay) ? root.days[root.selectedDay] : null
	}

	// Max hourly value across ALL 7 days (forecast + today's actuals). Used to
	// scale the Y axis so the grid stays stable when switching tabs, and so the
	// scale reflects the realistic envelope rather than a single day's peak.
	function _maxHourWh() {
		var m = 0
		for (var di = 0; di < root.days.length; ++di) {
			var day = root.days[di]
			for (var i = 0; i < 24; ++i) {
				if (day.forecastByHour[i] > m) m = day.forecastByHour[i]
				if (day.realByHour && day.realByHour[i] > m) m = day.realByHour[i]
			}
		}
		return m
	}

	function _formatKwh(wh) {
		if (wh === null || wh === undefined) return "—"
		return (wh / 1000).toFixed(2) + " kWh"
	}

	// "Nice" upper bound for the Y axis.
	//  - below 1 kWh: 1/2/5 × 10^n rounding (850 Wh → 1000, 320 → 500, …).
	//  - from 1 kWh up: round up to the next whole kWh (7.4 kWh → 8, 4.5 → 5).
	// The whole-kWh branch keeps the scale tight against the actual peak instead
	// of jumping by factor ×2 like a 1/2/5/10 rule would.
	function _niceMax(raw) {
		if (raw <= 0) return 1000
		if (raw < 1000) {
			var exp = Math.pow(10, Math.floor(Math.log(raw) / Math.LN10))
			var f = raw / exp
			var nice = (f <= 1) ? 1 : (f <= 2) ? 2 : (f <= 5) ? 5 : 10
			return nice * exp
		}
		return Math.ceil(raw / 1000) * 1000
	}

	// Compact scale-label formatter. Wh in, short kWh string out.
	function _fmtScale(wh) {
		if (wh <= 0) return "0"
		var k = wh / 1000
		if (k >= 10) return Math.round(k).toString()
		if (k >= 1)  return k.toFixed(1)
		return k.toFixed(2)
	}

	// =========================================================================
	// Lifecycle
	// =========================================================================

	Component.onCompleted: { fetchForecast(); fetchActual(); fetchIrradiance() }
	Timer { interval: 30 * 60 * 1000; repeat: true; running: true; onTriggered: root.fetchForecast() }
	Timer { interval:  5 * 60 * 1000; repeat: true; running: true; onTriggered: root.fetchActual() }
	Timer { interval:  5 * 60 * 1000; repeat: true; running: true; onTriggered: root.fetchIrradiance() }

	// =========================================================================
	// UI
	// =========================================================================

	ColumnLayout {
		anchors.fill: parent
		anchors.margins: 16
		spacing: 12

		// ----- Header --------------------------------------------------------
		RowLayout {
			Layout.fillWidth: true
			Label {
				//% "Solar Forecast"
				text: qsTrId("vrmsolarforecast_page_title")
				color: "#ffffff"
				font.pixelSize: 22
				font.bold: true
				Layout.fillWidth: true
			}
			Label {
				//% "Updated"
				text: qsTrId("vrmsolarforecast_updated_prefix") + " " + root.lastUpdate
				color: "#85858c"
				font.pixelSize: 12
			}
		}

		// ----- View toggle: Energy / Irradiance -----------------------------
		RowLayout {
			Layout.fillWidth: true
			spacing: 4
			Repeater {
				model: [
					//% "Energy"
					{ "mode": "energy",     "label": qsTrId("vrmsolarforecast_view_energy") },
					//% "Irradiance"
					{ "mode": "irradiance", "label": qsTrId("vrmsolarforecast_view_irradiance") }
				]
				delegate: Rectangle {
					Layout.fillWidth: true
					Layout.preferredHeight: 32
					radius: 6
					color: (root.viewMode === modelData.mode) ? "#33343c" : "#222227"
					border.color: (root.viewMode === modelData.mode) ? "#85858c" : "#2c2c32"
					border.width: 1
					Label {
						anchors.centerIn: parent
						text: modelData.label
						color: (root.viewMode === modelData.mode) ? "#ffffff" : "#85858c"
						font.pixelSize: 13
						font.bold: root.viewMode === modelData.mode
					}
					MouseArea {
						anchors.fill: parent
						onClicked: root.viewMode = modelData.mode
					}
				}
			}
		}

		// ----- Day selector tabs --------------------------------------------
		RowLayout {
			visible: root.viewMode === "energy"
			Layout.fillWidth: true
			spacing: 4
			Repeater {
				model: root.days
				delegate: Rectangle {
					Layout.fillWidth: true
					Layout.preferredHeight: 36
					radius: 6
					color: (root.selectedDay === index) ? "#2d5a2d" : "#26262c"
					border.color: (root.selectedDay === index) ? "#4caf50" : "#34343a"
					border.width: 1

					Label {
						anchors.centerIn: parent
						text: modelData.label
						color: "#ffffff"
						font.pixelSize: 13
						font.bold: root.selectedDay === index
					}

					MouseArea {
						anchors.fill: parent
						onClicked: root.selectedDay = index
					}
				}
			}
		}

		// ----- Chart --------------------------------------------------------
		RowLayout {
			id: chartRow
			visible: root.viewMode === "energy"
			Layout.fillWidth: true
			Layout.fillHeight: true
			spacing: 4

			// Selected day max value, rounded to a "nice" upper bound.
			property real niceMax: root._niceMax(root._maxHourWh())
			// Reserved at the bottom of the plot for hour labels.
			property real plotBottomReserve: 20
			// Reserved at the top for the "kWh" unit label so it doesn't overlap
			// with the max value tick.
			property real plotTopReserve: 26
			property var day: root._currentDay()

			// Y axis: 5 gridline values (0, 1/4, 1/2, 3/4, max).
			Item {
				id: yAxis
				Layout.preferredWidth: 44
				Layout.fillHeight: true

				Label {   // unit hint at the very top, right-aligned like the ticks
					anchors.top: parent.top
					anchors.topMargin: 2
					anchors.right: parent.right
					anchors.rightMargin: 4
					horizontalAlignment: Text.AlignRight
					text: "kWh"
					color: "#85858c"
					font.pixelSize: 10
					font.italic: true
				}

				Repeater {
					model: 5
					delegate: Label {
						property real frac: 1 - (index / 4)   // 1 → top, 0 → bottom
						anchors.right: parent.right
						anchors.rightMargin: 4
						y: chartRow.plotTopReserve
							+ (yAxis.height - chartRow.plotBottomReserve - chartRow.plotTopReserve)
								* (1 - frac)
							- (height / 2)
						text: root._fmtScale(chartRow.niceMax * frac)
						color: "#85858c"
						font.pixelSize: 10
					}
				}
			}

			// Plot area: grid + bars + hour labels.
			Item {
				id: chart
				Layout.fillWidth: true
				Layout.fillHeight: true

				// Horizontal gridlines, aligned with the Y axis values above.
				Repeater {
					model: 5
					delegate: Rectangle {
						property real frac: 1 - (index / 4)
						anchors.left: parent.left
						anchors.right: parent.right
						y: chartRow.plotTopReserve
							+ (chart.height - chartRow.plotBottomReserve - chartRow.plotTopReserve)
								* (1 - frac)
						height: 1
						// Baseline (frac=0) slightly brighter so the floor reads.
						color: (frac === 0) ? "#4a4a52" : "#34343a"
					}
				}

				Row {
					id: bars
					anchors.left: parent.left
					anchors.right: parent.right
					anchors.top: parent.top
					anchors.topMargin: chartRow.plotTopReserve
					anchors.bottom: parent.bottom
					anchors.bottomMargin: chartRow.plotBottomReserve
					spacing: 0

					Repeater {
						model: 24
						delegate: Item {
							width: bars.width / 24
							height: bars.height

							// Forecast bar (background, wider, translucent)
							Rectangle {
								anchors.bottom: parent.bottom
								anchors.horizontalCenter: parent.horizontalCenter
								width: parent.width * 0.75
								radius: 2
								color: "#4caf50"
								opacity: 0.45
								height: {
									if (!chartRow.day || chartRow.niceMax <= 0) return 0
									return (chartRow.day.forecastByHour[index] / chartRow.niceMax)
										* parent.height
								}
							}

							// Actual bar (foreground, narrower, opaque) — today only
							Rectangle {
								anchors.bottom: parent.bottom
								anchors.horizontalCenter: parent.horizontalCenter
								width: parent.width * 0.42
								radius: 2
								color: "#e0a020"
								visible: chartRow.day
									&& chartRow.day.realByHour
									&& chartRow.day.realByHour[index] >= 0
								height: {
									if (!chartRow.day || !chartRow.day.realByHour
											|| chartRow.niceMax <= 0) return 0
									var wh = chartRow.day.realByHour[index]
									if (wh < 0) return 0
									return (wh / chartRow.niceMax) * parent.height
								}
							}
						}
					}
				}

				// Hour axis labels (every 3 hours to stay readable).
				Row {
					anchors.bottom: parent.bottom
					anchors.left: parent.left
					anchors.right: parent.right
					spacing: 0
					Repeater {
						model: 24
						delegate: Item {
							width: bars.width / 24
							height: chartRow.plotBottomReserve - 2
							Label {
								visible: index % 3 === 0
								anchors.horizontalCenter: parent.horizontalCenter
								anchors.bottom: parent.bottom
								text: (index < 10 ? "0" : "") + index + "h"
								color: "#85858c"
								font.pixelSize: 10
							}
						}
					}
				}
			}
		}

		// ----- Irradiance chart (today, W/m² min/max/avg per hour) ----------
		RowLayout {
			id: irrRow
			visible: root.viewMode === "irradiance"
			Layout.fillWidth: true
			Layout.fillHeight: true
			spacing: 4

			property real niceMax: root._niceMaxIrr(root._irrDayMax())
			property real plotBottomReserve: 20
			property real plotTopReserve: 26

			// Y axis: 5 gridline values (0 … niceMax).
			Item {
				id: irrYAxis
				Layout.preferredWidth: 44
				Layout.fillHeight: true

				Label {
					anchors.top: parent.top
					anchors.topMargin: 2
					anchors.right: parent.right
					anchors.rightMargin: 4
					horizontalAlignment: Text.AlignRight
					text: "W/m²"
					color: "#85858c"
					font.pixelSize: 10
					font.italic: true
				}
				Repeater {
					model: 5
					delegate: Label {
						property real frac: 1 - (index / 4)
						anchors.right: parent.right
						anchors.rightMargin: 4
						y: irrRow.plotTopReserve
							+ (irrYAxis.height - irrRow.plotBottomReserve - irrRow.plotTopReserve)
								* (1 - frac)
							- (height / 2)
						text: Math.round(irrRow.niceMax * frac)
						color: "#85858c"
						font.pixelSize: 10
					}
				}
			}

			// Plot area: grid + min-max bars + avg ticks + hour labels.
			Item {
				id: irrChart
				Layout.fillWidth: true
				Layout.fillHeight: true

				Repeater {
					model: 5
					delegate: Rectangle {
						property real frac: 1 - (index / 4)
						anchors.left: parent.left
						anchors.right: parent.right
						y: irrRow.plotTopReserve
							+ (irrChart.height - irrRow.plotBottomReserve - irrRow.plotTopReserve)
								* (1 - frac)
						height: 1
						color: (frac === 0) ? "#4a4a52" : "#34343a"
					}
				}

				Row {
					id: irrBars
					anchors.left: parent.left
					anchors.right: parent.right
					anchors.top: parent.top
					anchors.topMargin: irrRow.plotTopReserve
					anchors.bottom: parent.bottom
					anchors.bottomMargin: irrRow.plotBottomReserve
					spacing: 0

					Repeater {
						model: 24
						delegate: Item {
							id: irrCell
							width: irrBars.width / 24
							height: irrBars.height
							property var b: (root.irradByHour.length > index) ? root.irradByHour[index] : null

							// Min–max range bar (translucent).
							Rectangle {
								visible: irrCell.b !== null && irrRow.niceMax > 0
								anchors.horizontalCenter: parent.horizontalCenter
								anchors.bottom: parent.bottom
								width: parent.width * 0.34
								radius: 2
								color: "#3d8bf0"
								opacity: 0.40
								anchors.bottomMargin: irrCell.b
									? (irrCell.b.min / irrRow.niceMax) * irrCell.height : 0
								height: {
									if (!irrCell.b || irrRow.niceMax <= 0) return 0
									var hh = ((irrCell.b.max - irrCell.b.min) / irrRow.niceMax)
										* irrCell.height
									return Math.max(hh, 2)
								}
							}

							// Average marker (gold horizontal tick).
							Rectangle {
								visible: irrCell.b !== null && irrRow.niceMax > 0
								anchors.horizontalCenter: parent.horizontalCenter
								width: parent.width * 0.60
								height: 2
								radius: 1
								color: "#ffd24a"
								y: (irrCell.b && irrRow.niceMax > 0)
									? irrCell.height - (irrCell.b.avg / irrRow.niceMax) * irrCell.height - 1
									: 0
							}
						}
					}
				}

				// Hour axis labels (every 3 hours).
				Row {
					anchors.bottom: parent.bottom
					anchors.left: parent.left
					anchors.right: parent.right
					spacing: 0
					Repeater {
						model: 24
						delegate: Item {
							width: irrBars.width / 24
							height: irrRow.plotBottomReserve - 2
							Label {
								visible: index % 3 === 0
								anchors.horizontalCenter: parent.horizontalCenter
								anchors.bottom: parent.bottom
								text: (index < 10 ? "0" : "") + index + "h"
								color: "#85858c"
								font.pixelSize: 10
							}
						}
					}
				}
			}
		}

		// ----- Irradiance legend / day stats --------------------------------
		RowLayout {
			visible: root.viewMode === "irradiance"
			Layout.fillWidth: true
			spacing: 24

			ColumnLayout {
				Layout.fillWidth: true
				spacing: 2
				Label {
					//% "Peak"
					text: qsTrId("vrmsolarforecast_label_peak")
					color: "#85858c"; font.pixelSize: 12
				}
				RowLayout {
					spacing: 8
					Rectangle {
						Layout.preferredWidth: 12
						Layout.preferredHeight: 12
						color: "#3d8bf0"
						opacity: 0.6
						radius: 2
					}
					Label {
						text: root._fmtIrr(root._irrDayMax())
						color: "#ffffff"
						font.pixelSize: 18
						font.bold: true
					}
				}
			}

			ColumnLayout {
				Layout.fillWidth: true
				spacing: 2
				Label {
					//% "Average"
					text: qsTrId("vrmsolarforecast_label_average")
					color: "#85858c"; font.pixelSize: 12
				}
				RowLayout {
					spacing: 8
					Rectangle {
						Layout.preferredWidth: 12
						Layout.preferredHeight: 12
						color: "#ffd24a"
						radius: 2
					}
					Label {
						text: root._fmtIrr(root._irrDayAvg())
						color: "#ffffff"
						font.pixelSize: 18
						font.bold: true
					}
				}
			}
		}

		// ----- Totals -------------------------------------------------------
		RowLayout {
			visible: root.viewMode === "energy"
			Layout.fillWidth: true
			spacing: 24

			ColumnLayout {
				Layout.fillWidth: true
				spacing: 2
				// No forecast on past days.
				visible: root._currentDay() && !root._currentDay().isPast
				Label {
					//% "Forecast"
					text: qsTrId("vrmsolarforecast_label_forecast")
					color: "#85858c"; font.pixelSize: 12
				}
				RowLayout {
					spacing: 8
					Rectangle {
						Layout.preferredWidth: 12
						Layout.preferredHeight: 12
						color: "#4caf50"
						opacity: 0.6
						radius: 2
					}
					Label {
						text: root._currentDay()
							? root._formatKwh(root._currentDay().totalForecastWh)
							: "—"
						color: "#ffffff"
						font.pixelSize: 18
						font.bold: true
					}
				}
			}

			ColumnLayout {
				Layout.fillWidth: true
				spacing: 2
				// Actuals are shown for past days AND today (anything with data).
				visible: root._currentDay() && root._currentDay().realByHour !== null
				Label {
					//% "Produced (actual)"
					text: qsTrId("vrmsolarforecast_label_actual")
					color: "#85858c"; font.pixelSize: 12
				}
				RowLayout {
					spacing: 8
					Rectangle {
						Layout.preferredWidth: 12
						Layout.preferredHeight: 12
						color: "#e0a020"
						radius: 2
					}
					Label {
						text: root._currentDay()
							? root._formatKwh(root._currentDay().totalRealWh)
							: "—"
						color: "#ffffff"
						font.pixelSize: 18
						font.bold: true
					}
				}
			}
		}

		// ----- Status / debug line -----------------------------------------
		Label {
			Layout.fillWidth: true
			text: root.statusMessage
			color: "#85858c"
			font.pixelSize: 11
			elide: Text.ElideRight
			visible: text.length > 0 && text !== "Loading…"
		}
	}
}
