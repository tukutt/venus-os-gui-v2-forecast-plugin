/*
** FlowEdge — a line between two points of the energy-flow diagram, with
** dots travelling along it in the direction of the power flow.
**
** power > 0 flows from (fromX, fromY) to (toX, toY); power < 0 the other way.
** The dot speed grows with |power|. Below `threshold` the line is drawn idle
** and no animation runs, so a quiet system costs no CPU.
*/

import QtQuick
import Victron.GuiPlugins

Item {
	id: edge

	property real fromX
	property real fromY
	property real toX
	property real toY
	property real power
	property bool valid: true
	property color accent: PluginPalette.color_brand
	property real threshold: 10
	// Power at which the dots reach their top speed.
	property real fullScalePower: 5000

	readonly property bool active: valid && Math.abs(power) >= threshold
	readonly property real length: Math.max(1, Math.sqrt(Math.pow(toX - fromX, 2) + Math.pow(toY - fromY, 2)))
	// Pixels per second.
	readonly property real speed: 25 + 115 * Math.min(Math.abs(power) / fullScalePower, 1)
	readonly property int dotCount: Math.max(2, Math.round(length / 36))
	// 0..1 position of the first dot along the line.
	property real phase: 0

	Rectangle {
		x: edge.fromX
		y: edge.fromY - height / 2
		width: edge.length
		height: 2
		radius: 1
		transformOrigin: Item.Left
		rotation: Math.atan2(edge.toY - edge.fromY, edge.toX - edge.fromX) * 180 / Math.PI
		color: edge.active ? Qt.alpha(edge.accent, 0.4) : Qt.alpha(PluginPalette.color_font_secondary, 0.2)
	}

	FrameAnimation {
		running: edge.active && edge.visible
		onTriggered: edge.phase = (edge.phase + frameTime * edge.speed / edge.length) % 1
	}

	Repeater {
		model: edge.active ? edge.dotCount : 0
		delegate: Rectangle {
			id: dot
			required property int index
			readonly property real offset: (edge.phase + dot.index / edge.dotCount) % 1
			readonly property real t: edge.power >= 0 ? dot.offset : 1 - dot.offset

			width: 6
			height: 6
			radius: 3
			color: edge.accent
			x: edge.fromX + (edge.toX - edge.fromX) * dot.t - width / 2
			y: edge.fromY + (edge.toY - edge.fromY) * dot.t - height / 2
		}
	}
}
