/*
** BatteryTile — system battery: SoC bar, power and direction, voltage,
** temperature, time to go.
*/

import QtQuick
import Victron.GuiPlugins

DashTile {
	id: tile

	required property EnergyData energy

	//% "Battery"
	title: qsTrId("energydashboard_battery")
	iconSource: PluginIcons.battery
	accent: PluginPalette.color_success
	visible: energy.batteryValid

	function _timeToGo(seconds) {
		if (!(seconds > 0)) return "--"
		var h = Math.floor(seconds / 3600)
		var m = Math.floor((seconds % 3600) / 60)
		return h > 0 ? h + " h " + (m < 10 ? "0" : "") + m : m + " min"
	}

	SocBar {
		soc: tile.energy.batterySocValue
		accent: PluginPalette.color_success
	}

	InfoRow {
		//% "State of charge"
		label: qsTrId("energydashboard_soc")
		value: tile.energy.batterySocValue
		unit: PluginUnit.Percentage
		decimals: 0
	}

	InfoRow {
		label: tile.energy.batteryPower > 10
			//% "Charging"
			? qsTrId("energydashboard_battery_charging")
			: tile.energy.batteryPower < -10
				//% "Discharging"
				? qsTrId("energydashboard_battery_discharging")
				//% "Idle"
				: qsTrId("energydashboard_battery_idle")
		value: Math.abs(tile.energy.batteryPower)
		unit: PluginUnit.Watt
	}

	InfoRow {
		//% "Voltage"
		label: qsTrId("energydashboard_voltage")
		value: tile.energy.batteryVoltage.valid ? tile.energy.batteryVoltage.value : NaN
		unit: PluginUnit.Volt_DC
		decimals: 1
	}

	InfoRow {
		visible: tile.energy.batteryTemperature.valid
		//% "Temperature"
		label: qsTrId("energydashboard_temperature")
		text: tile.energy.batteryTemperature.valid
			? tile.energy.batteryTemperature.value.toFixed(1) + " °C" : "--"
	}

	InfoRow {
		visible: tile.energy.batteryTimeToGo.valid && tile.energy.batteryTimeToGo.value > 0
		//% "Time to go"
		label: qsTrId("energydashboard_time_to_go")
		text: tile._timeToGo(tile.energy.batteryTimeToGo.value)
	}
}
