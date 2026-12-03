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
**
** Plugin API: only Victron.GuiPlugins + Qt modules (no Victron.VenusOS).
** Text is drawn with PluginLabel and every colour comes from PluginPalette,
** so the panel follows light/dark mode and custom branding.
*/

import QtQuick
import QtQuick.Layouts
import Victron.GuiPlugins

Rectangle {
	id: root

	// Replaced at deploy time by sed in scripts/deploy.sh from .env values.
	// The literal "@VRM_..._@" markers should never reach the device.
	property string vrmToken: "@VRM_TOKEN@"
	property string vrmInstallationId: "@VRM_INSTALLATION_ID@"

	// Portrait layout (Remote Console on a phone): smaller tabs, stacked totals.
	readonly property bool portrait: PluginPalette.orientation === Qt.PortraitOrientation

	// Series colours, taken from the palette roles so they follow the theme.
	readonly property color colorForecast: PluginPalette.color_success
	readonly property color colorActual: PluginPalette.color_warning
	readonly property color colorIrradiance: PluginPalette.color_info
	readonly property color colorGrid: Qt.alpha(PluginPalette.color_font_secondary, 0.25)
	readonly property color colorBaseline: Qt.alpha(PluginPalette.color_font_secondary, 0.5)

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
	// Solar irradiance (W/m²) from the SolarSense 750, overlaid on the energy
	// chart of the selected day as a min–max band + average line on a secondary
	// (right-hand) axis. Available for past days and today; future days have none.
	// VE.Bus instance of the meteorological sensor on this install. The token
	// and installation id are deploy-specific anyway, so hardcoding the
	// instance here is consistent; bump it if VRM ever renumbers the sensor.
	readonly property int meteoInstance: 40
	// Raw irradiance series ([ts_SECONDS, W/m²] pairs — note: seconds, unlike
	// the forecast/kwh stats above which are in milliseconds).
	property var irradianceSeries: []

	// Computed per-day buckets, rebuilt when raw series change.
	property var days: []
	// Default tab = today, not yesterday.
	property int selectedDay: todayIndex

	property string lastUpdate: "—"
	property string statusMessage: "Loading…"

	color: PluginPalette.color_background_secondary
	radius: 8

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
		// Cover the whole displayed window (earliest day .. now) so past days
		// (e.g. yesterday) also get their irradiance overlay.
		var start = _startOfTodayEpoch() + root.dayOffsetStart * 86400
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
			_rebuildDays()
		}, function (err) {
			// Irradiance is an optional overlay: if there is no SolarSense (or the
			// meteo instance differs), VRM returns an error or empty data. Treat it
			// as "no irradiance" — clear any stale overlay and stay silent so the
			// status line keeps showing only forecast/actual issues.
			root.irradianceSeries = []
			_rebuildDays()
		})
	}

	// Peak irradiance max across ALL displayed days — used to scale the
	// secondary (right) axis so it stays stable when switching tabs.
	function _maxIrr() {
		var m = 0
		for (var di = 0; di < root.days.length; ++di) {
			var ih = root.days[di].irradByHour
			if (!ih) continue
			for (var i = 0; i < ih.length; ++i) {
				if (ih[i] && ih[i].max > m) m = ih[i].max
			}
		}
		return m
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

	// Peak irradiance for the selected day, or null if that day has no data.
	function _currentIrrPeak() {
		var d = _currentDay()
		if (!d || !d.irradByHour) return null
		var m = null
		for (var h = 0; h < d.irradByHour.length; ++h) {
			var b = d.irradByHour[h]
			if (b && (m === null || b.max > m)) m = b.max
		}
		return m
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
				// Irradiance overlay: 24 hourly {min,max,avg} (or null per hour),
				// or null for the whole day when no irradiance is expected (future).
				"irradByHour":   hasActuals ? null : null,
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

		// Irradiance: per-day, per-hour min/max/avg. Accept only days that can
		// have data (same as actuals: realByHour != null). Timestamps are in
		// SECONDS here, so ×1000 before indexing.
		var irrAcc = []
		for (var b = 0; b < buckets.length; ++b) {
			if (buckets[b].realByHour === null) { irrAcc.push(null); continue }
			var slots = []
			for (var s = 0; s < 24; ++s) slots.push({ min: 0, max: 0, sum: 0, n: 0 })
			irrAcc.push(slots)
		}
		for (var m = 0; m < root.irradianceSeries.length; ++m) {
			var pt3 = root.irradianceSeries[m]
			if (!Array.isArray(pt3) || pt3.length < 2) continue
			var v3 = pt3[1]
			if (typeof v3 !== "number" || isNaN(v3)) continue
			var ts3 = pt3[0] * 1000
			var idx3 = Math.floor((ts3 - startMs) / dayMs) - root.dayOffsetStart
			if (idx3 < 0 || idx3 >= root.dayCount) continue
			if (irrAcc[idx3] === null) continue
			var h3 = new Date(ts3).getHours()
			var a3 = irrAcc[idx3][h3]
			if (a3.n === 0) { a3.min = v3; a3.max = v3 }
			else { if (v3 < a3.min) a3.min = v3; if (v3 > a3.max) a3.max = v3 }
			a3.sum += v3
			a3.n += 1
		}
		for (var bi = 0; bi < buckets.length; ++bi) {
			if (irrAcc[bi] === null) continue
			var out24 = []
			var any = false
			for (var hh = 0; hh < 24; ++hh) {
				var aa = irrAcc[bi][hh]
				if (aa.n > 0) { out24.push({ "min": aa.min, "max": aa.max, "avg": aa.sum / aa.n }); any = true }
				else out24.push(null)
			}
			buckets[bi].irradByHour = any ? out24 : null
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
		anchors.margins: root.portrait ? 10 : 16
		spacing: root.portrait ? 8 : 12

		// ----- Header --------------------------------------------------------
		// The status bar already shows the page title, so the header only
		// carries the last-update time.
		RowLayout {
			Layout.fillWidth: true
			Item { Layout.fillWidth: true }
			PluginLabel {
				//% "Updated"
				text: qsTrId("vrmsolarforecast_updated_prefix") + " " + root.lastUpdate
				color: PluginPalette.color_font_secondary
				fontSize: PluginPalette.font_size_small
			}
		}

		// ----- Day selector tabs --------------------------------------------
		RowLayout {
			Layout.fillWidth: true
			spacing: root.portrait ? 2 : 4
			Repeater {
				model: root.days
				delegate: Rectangle {
					readonly property bool selected: root.selectedDay === index

					Layout.fillWidth: true
					Layout.preferredHeight: root.portrait ? 32 : 36
					radius: 6
					color: selected
						? Qt.tint(PluginPalette.color_background_primary, Qt.alpha(root.colorForecast, 0.35))
						: PluginPalette.color_background_primary
					border.color: selected ? root.colorForecast : root.colorGrid
					border.width: 1

					PluginLabel {
						anchors.fill: parent
						anchors.leftMargin: 2
						anchors.rightMargin: 2
						horizontalAlignment: Text.AlignHCenter
						verticalAlignment: Text.AlignVCenter
						elide: Text.ElideRight
						text: modelData.label
						color: parent.selected ? PluginPalette.color_font_primary : PluginPalette.color_font_secondary
						fontSize: PluginPalette.font_size_small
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
			Layout.fillWidth: true
			Layout.fillHeight: true
			spacing: 4

			// Selected day max value, rounded to a "nice" upper bound.
			property real niceMax: root._niceMax(root._maxHourWh())
			// Secondary axis (irradiance, W/m²) max, stable across tabs.
			property real irrNiceMax: root._niceMaxIrr(root._maxIrr())
			// Reserved at the bottom of the plot for hour labels.
			property real plotBottomReserve: 20
			// Reserved at the top for the "kWh" unit label so it doesn't overlap
			// with the max value tick.
			property real plotTopReserve: 26
			property var day: root._currentDay()
			// Axis tick text size: a bit below the caption size.
			readonly property int tickSize: Math.round(PluginPalette.font_size_small * 0.8)

			// Y axis: 5 gridline values (0, 1/4, 1/2, 3/4, max).
			Item {
				id: yAxis
				Layout.preferredWidth: root.portrait ? 34 : 44
				Layout.fillHeight: true

				PluginLabel {   // unit hint at the very top, right-aligned like the ticks
					anchors.top: parent.top
					anchors.topMargin: 2
					anchors.right: parent.right
					anchors.rightMargin: 4
					text: "kWh"
					color: PluginPalette.color_font_secondary
					fontSize: chartRow.tickSize
				}

				Repeater {
					model: 5
					delegate: PluginLabel {
						property real frac: 1 - (index / 4)   // 1 → top, 0 → bottom
						anchors.right: parent.right
						anchors.rightMargin: 4
						y: chartRow.plotTopReserve
							+ (yAxis.height - chartRow.plotBottomReserve - chartRow.plotTopReserve)
								* (1 - frac)
							- (height / 2)
						text: root._fmtScale(chartRow.niceMax * frac)
						color: PluginPalette.color_font_secondary
						fontSize: chartRow.tickSize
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
						color: (frac === 0) ? root.colorBaseline : root.colorGrid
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
								color: root.colorForecast
								opacity: 0.45
								height: {
									if (!chartRow.day || chartRow.niceMax <= 0) return 0
									return (chartRow.day.forecastByHour[index] / chartRow.niceMax)
										* parent.height
								}
							}

							// Actual bar (foreground, narrower, opaque) — past days and today
							Rectangle {
								anchors.bottom: parent.bottom
								anchors.horizontalCenter: parent.horizontalCenter
								width: parent.width * 0.42
								radius: 2
								color: root.colorActual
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

				// Irradiance overlay (secondary W/m² axis): min–max whiskers +
				// average line, for the selected day. Drawn on a Canvas so the
				// average reads as a continuous curve over the energy bars.
				Canvas {
					id: irrCanvas
					anchors.left: parent.left
					anchors.right: parent.right
					anchors.top: parent.top
					anchors.topMargin: chartRow.plotTopReserve
					anchors.bottom: parent.bottom
					anchors.bottomMargin: chartRow.plotBottomReserve

					Connections {
						target: chartRow
						function onDayChanged() { irrCanvas.requestPaint() }
						function onIrrNiceMaxChanged() { irrCanvas.requestPaint() }
					}
					Connections {
						target: root
						function onColorIrradianceChanged() { irrCanvas.requestPaint() }
					}
					onWidthChanged: requestPaint()
					onHeightChanged: requestPaint()

					onPaint: {
						var ctx = getContext("2d")
						ctx.reset()
						var day = chartRow.day
						var nm = chartRow.irrNiceMax
						if (!day || !day.irradByHour || nm <= 0)
							return
						var ih = day.irradByHour
						var n = 24
						var colW = width / n
						// Canvas wants a CSS colour string, not a QML color.
						var irrColor = root.colorIrradiance.toString()
						function xc(h) { return (h + 0.5) * colW }
						function yv(v) { return height - (v / nm) * height }

						// Min–max whisker: a vertical line from min to max with small
						// horizontal caps, in a contrasting colour so it reads over
						// the energy bars.
						ctx.strokeStyle = irrColor
						ctx.lineWidth = 2
						ctx.lineCap = "butt"
						var cap = Math.min(colW * 0.22, 6)   // half-width of the caps
						for (var h = 0; h < n; ++h) {
							var b = ih[h]
							if (!b) continue
							var x0 = xc(h)
							var yMax = yv(b.max)
							var yMin = yv(b.min)
							ctx.beginPath()
							ctx.moveTo(x0, yMax)
							ctx.lineTo(x0, yMin)
							ctx.moveTo(x0 - cap, yMax); ctx.lineTo(x0 + cap, yMax)
							ctx.moveTo(x0 - cap, yMin); ctx.lineTo(x0 + cap, yMin)
							ctx.stroke()
						}

						// Average line (break on hours without data).
						ctx.lineJoin = "round"
						ctx.beginPath()
						var started = false
						for (h = 0; h < n; ++h) {
							var b2 = ih[h]
							if (!b2) { started = false; continue }
							var x = xc(h), y = yv(b2.avg)
							if (!started) { ctx.moveTo(x, y); started = true }
							else ctx.lineTo(x, y)
						}
						ctx.stroke()

						// Average dots.
						ctx.fillStyle = irrColor
						for (h = 0; h < n; ++h) {
							var b3 = ih[h]
							if (!b3) continue
							ctx.beginPath()
							ctx.arc(xc(h), yv(b3.avg), 2.2, 0, 2 * Math.PI)
							ctx.fill()
						}
					}
				}

				// Hour axis labels (every 3 hours, every 6 in portrait).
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
							PluginLabel {
								visible: index % (root.portrait ? 6 : 3) === 0
								anchors.horizontalCenter: parent.horizontalCenter
								anchors.bottom: parent.bottom
								text: (index < 10 ? "0" : "") + index + "h"
								color: PluginPalette.color_font_secondary
								fontSize: chartRow.tickSize
							}
						}
					}
				}
			}
			// Secondary Y axis (right): irradiance in W/m², same colour as the
			// overlay. Hidden until there is irradiance data.
			Item {
				id: yAxisRight
				Layout.preferredWidth: root.portrait ? 34 : 44
				Layout.fillHeight: true
				// Only show the secondary axis when the selected day actually has an
				// irradiance overlay (e.g. no SolarSense → never shown).
				visible: root._currentIrrPeak() !== null

				PluginLabel {
					anchors.top: parent.top
					anchors.topMargin: 2
					anchors.left: parent.left
					anchors.leftMargin: 4
					text: "W/m²"
					color: root.colorIrradiance
					fontSize: chartRow.tickSize
				}
				Repeater {
					model: 5
					delegate: PluginLabel {
						property real frac: 1 - (index / 4)
						anchors.left: parent.left
						anchors.leftMargin: 4
						y: chartRow.plotTopReserve
							+ (yAxisRight.height - chartRow.plotBottomReserve - chartRow.plotTopReserve)
								* (1 - frac)
							- (height / 2)
						text: Math.round(chartRow.irrNiceMax * frac)
						color: root.colorIrradiance
						fontSize: chartRow.tickSize
					}
				}
			}
		}

		// ----- Totals -------------------------------------------------------
		// One row in landscape, one block per line in portrait.
		GridLayout {
			Layout.fillWidth: true
			columns: root.portrait ? 1 : 3
			columnSpacing: 24
			rowSpacing: 6

			TotalBlock {
				// No forecast on past days.
				visible: root._currentDay() && !root._currentDay().isPast
				//% "Forecast"
				label: qsTrId("vrmsolarforecast_label_forecast")
				swatchColor: Qt.alpha(root.colorForecast, 0.6)
				value: root._currentDay() ? root._formatKwh(root._currentDay().totalForecastWh) : "—"
			}

			TotalBlock {
				// Actuals are shown for past days AND today (anything with data).
				visible: root._currentDay() && root._currentDay().realByHour !== null
				//% "Produced (actual)"
				label: qsTrId("vrmsolarforecast_label_actual")
				swatchColor: root.colorActual
				value: root._currentDay() ? root._formatKwh(root._currentDay().totalRealWh) : "—"
			}

			TotalBlock {
				// Irradiance overlay legend — peak W/m² for the selected day.
				visible: root._currentIrrPeak() !== null
				//% "Irradiance"
				label: qsTrId("vrmsolarforecast_view_irradiance")
				swatchColor: root.colorIrradiance
				value: root._fmtIrr(root._currentIrrPeak())
			}
		}

		// ----- Status / debug line -----------------------------------------
		PluginLabel {
			Layout.fillWidth: true
			text: root.statusMessage
			color: PluginPalette.color_font_secondary
			fontSize: PluginPalette.font_size_small
			elide: Text.ElideRight
			visible: text.length > 0 && text !== "Loading…"
		}
	}

	// A legend entry under the chart: caption, colour swatch and value.
	// In portrait the caption and value share one line to save height.
	component TotalBlock: GridLayout {
		id: block

		property string label
		property color swatchColor
		property string value
		// Inline components can't see the outer `root` id: read the palette directly.
		readonly property bool portrait: PluginPalette.orientation === Qt.PortraitOrientation

		Layout.fillWidth: true
		columns: block.portrait ? 3 : 2
		columnSpacing: 8
		rowSpacing: 2

		PluginLabel {
			Layout.columnSpan: block.portrait ? 1 : 2
			Layout.fillWidth: block.portrait
			text: block.label
			color: PluginPalette.color_font_secondary
			fontSize: PluginPalette.font_size_small
		}
		Rectangle {
			Layout.preferredWidth: 12
			Layout.preferredHeight: 12
			Layout.alignment: Qt.AlignVCenter
			color: block.swatchColor
			radius: 2
		}
		PluginLabel {
			text: block.value
			fontSize: block.portrait ? PluginPalette.font_size_medium : PluginPalette.font_size_large
		}
	}
}
