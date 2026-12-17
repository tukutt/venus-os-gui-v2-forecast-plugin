/*
** EnergyFlow — animated diagram: Solar, Grid, Battery and Car around the
** House. Every line goes through the house node, which stands for the AC bus.
**
**      Solar           Grid
**           \         /
**             House
**           /         \
**    Battery           Car
*/

import QtQuick
import Victron.GuiPlugins

Item {
	id: root

	required property EnergyData energy

	readonly property real diameter: Math.max(64, Math.min(110, Math.min(width, height) * 0.26))
	// Room for the name label under each circle.
	readonly property real labelReserve: PluginPalette.font_size_small + 8
	readonly property real leftX: Math.max(diameter / 2 + 4, width * 0.18)
	readonly property real rightX: width - leftX
	readonly property real topY: diameter / 2 + 4
	readonly property real bottomY: height - diameter / 2 - labelReserve
	readonly property real centerX: width / 2
	readonly property real centerY: (topY + bottomY) / 2

	readonly property bool hasCar: energy.evChargers.count > 0 || energy.vehicles.count > 0

	readonly property color solarColor: PluginPalette.color_warning
	readonly property color gridColor: PluginPalette.color_font_secondary
	readonly property color batteryColor: PluginPalette.color_success
	readonly property color carColor: PluginPalette.color_info

	// First vehicle with a state of charge, shown on the car node.
	PluginDataItem {
		id: firstVehicleSoc
		uid: root.energy.vehicles.count > 0 ? root.energy.vehicles.serviceUidAt(0) + "/Soc" : ""
	}

	// ----- Lines (under the nodes) ------------------------------------------
	FlowEdge {
		anchors.fill: parent
		fromX: root.leftX; fromY: root.topY
		toX: root.centerX; toY: root.centerY
		power: root.energy.solarPower
		valid: root.energy.solarValid
		accent: root.solarColor
	}
	FlowEdge {
		anchors.fill: parent
		fromX: root.rightX; fromY: root.topY
		toX: root.centerX; toY: root.centerY
		power: root.energy.gridPower          // + import: grid → house
		valid: root.energy.gridValid
		accent: root.gridColor
	}
	FlowEdge {
		anchors.fill: parent
		fromX: root.leftX; fromY: root.bottomY
		toX: root.centerX; toY: root.centerY
		power: -root.energy.batteryPower      // discharging: battery → house
		valid: root.energy.batteryValid
		accent: root.batteryColor
	}
	FlowEdge {
		anchors.fill: parent
		visible: root.hasCar
		fromX: root.rightX; fromY: root.bottomY
		toX: root.centerX; toY: root.centerY
		power: -root.energy.evPower           // charging: house → car
		accent: root.carColor
	}

	// ----- Nodes -------------------------------------------------------------
	FlowNode {
		centerX: root.leftX; centerY: root.topY
		diameter: root.diameter
		accent: root.solarColor
		iconSource: Qt.resolvedUrl("icon_sun.svg")
		//% "Solar"
		name: qsTrId("energydashboard_solar")
		power: root.energy.solarValid ? root.energy.solarPower : NaN
	}

	FlowNode {
		centerX: root.rightX; centerY: root.topY
		diameter: root.diameter
		accent: root.gridColor
		iconSource: Qt.resolvedUrl("icon_grid.svg")
		//% "Grid"
		name: qsTrId("energydashboard_grid")
		power: root.energy.gridValid ? Math.abs(root.energy.gridPower) : NaN
		caption: !root.energy.gridValid || Math.abs(root.energy.gridPower) < 10 ? ""
			: root.energy.gridPower > 0
				//% "Import"
				? qsTrId("energydashboard_grid_import")
				//% "Export"
				: qsTrId("energydashboard_grid_export")
	}

	FlowNode {
		centerX: root.centerX; centerY: root.centerY
		diameter: root.diameter * 1.1
		accent: PluginPalette.color_font_primary
		iconSource: Qt.resolvedUrl("icon_house.svg")
		//% "House"
		name: qsTrId("energydashboard_house")
		power: root.energy.houseValid ? root.energy.housePower : NaN
	}

	FlowNode {
		centerX: root.leftX; centerY: root.bottomY
		diameter: root.diameter
		accent: root.batteryColor
		iconSource: PluginIcons.battery
		//% "Battery"
		name: qsTrId("energydashboard_battery")
		power: root.energy.batteryValid ? Math.abs(root.energy.batteryPower) : NaN
		caption: isNaN(root.energy.batterySocValue) ? "" : Math.round(root.energy.batterySocValue) + " %"
		captionColor: root.batteryColor
	}

	FlowNode {
		visible: root.hasCar
		centerX: root.rightX; centerY: root.bottomY
		diameter: root.diameter
		accent: root.carColor
		iconSource: Qt.resolvedUrl("icon_car.svg")
		name: root.energy.vehicles.count > 0
			? root.energy.vehicles.nameAt(0)
			//% "Car"
			: qsTrId("energydashboard_car")
		power: root.energy.evChargers.count > 0 ? root.energy.evPower : NaN
		caption: firstVehicleSoc.valid ? Math.round(firstVehicleSoc.value) + " %" : ""
		captionColor: root.carColor
	}
}
