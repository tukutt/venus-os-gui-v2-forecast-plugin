/*
** VehiclesTile — every EV that reports a state of charge (service `ev`) and
** every EV charger (service `evcharger`).
*/

import QtQuick
import Victron.GuiPlugins

DashTile {
	id: tile

	required property EnergyData energy

	//% "Vehicles"
	title: qsTrId("energydashboard_vehicles")
	iconSource: Qt.resolvedUrl("icon_car.svg")
	accent: PluginPalette.color_info
	visible: energy.vehicles.count > 0 || energy.evChargers.count > 0

	// Texts of com.victronenergy.evcharger /Status (gui-v2 VenusOS.Evcs_Status).
	function _chargerStatus(status) {
		switch (status) {
		//% "Disconnected"
		case 0: return qsTrId("energydashboard_evcs_disconnected")
		//% "Connected"
		case 1: return qsTrId("energydashboard_evcs_connected")
		//% "Charging"
		case 2: return qsTrId("energydashboard_evcs_charging")
		//% "Charged"
		case 3: return qsTrId("energydashboard_evcs_charged")
		//% "Waiting for sun"
		case 4: return qsTrId("energydashboard_evcs_waiting_sun")
		//% "Waiting for RFID"
		case 5: return qsTrId("energydashboard_evcs_waiting_rfid")
		//% "Waiting for start"
		case 6: return qsTrId("energydashboard_evcs_waiting_start")
		//% "Low battery SOC"
		case 7: return qsTrId("energydashboard_evcs_low_soc")
		//% "Charging limit"
		case 20: return qsTrId("energydashboard_evcs_charging_limit")
		//% "Start charging"
		case 21: return qsTrId("energydashboard_evcs_start_charging")
		//% "Switching to 3 phases"
		case 22: return qsTrId("energydashboard_evcs_three_phase")
		//% "Switching to 1 phase"
		case 23: return qsTrId("energydashboard_evcs_single_phase")
		//% "Stop charging"
		case 24: return qsTrId("energydashboard_evcs_stop_charging")
		//% "Standby"
		case 25: return qsTrId("energydashboard_evcs_standby")
		}
		//% "Error"
		return status >= 8 && status <= 14 ? qsTrId("energydashboard_evcs_error") : "--"
	}

	function _chargerMode(mode) {
		switch (mode) {
		//% "Manual"
		case 0: return qsTrId("energydashboard_evcs_mode_manual")
		//% "Auto"
		case 1: return qsTrId("energydashboard_evcs_mode_auto")
		//% "Scheduled"
		case 2: return qsTrId("energydashboard_evcs_mode_scheduled")
		}
		return "--"
	}

	// ----- Vehicles ----------------------------------------------------------
	Repeater {
		model: tile.energy.vehicles
		delegate: Column {
			id: vehicle

			required property string name
			required property string serviceUid

			width: tile.innerWidth
			spacing: 4

			PluginDataItem { id: socItem; uid: vehicle.serviceUid + "/Soc" }
			PluginDataItem { id: targetSocItem; uid: vehicle.serviceUid + "/TargetSoc" }
			PluginDataItem { id: rangeItem; uid: vehicle.serviceUid + "/RangeToGo" }
			PluginDataItem { id: atSiteItem; uid: vehicle.serviceUid + "/AtSite" }

			PluginLabel {
				text: vehicle.name
				fontSize: PluginPalette.font_size_small
			}
			SocBar {
				soc: socItem.valid ? socItem.value : NaN
				target: targetSocItem.valid ? targetSocItem.value : NaN
				accent: PluginPalette.color_info
			}
			InfoRow {
				//% "State of charge"
				label: qsTrId("energydashboard_soc")
				text: (socItem.valid ? Math.round(socItem.value) + " %" : "--")
					+ (targetSocItem.valid ? "  →  " + Math.round(targetSocItem.value) + " %" : "")
			}
			InfoRow {
				visible: rangeItem.valid
				//% "Range"
				label: qsTrId("energydashboard_range")
				text: rangeItem.valid ? Math.round(rangeItem.value) + " km" : "--"
			}
			InfoRow {
				visible: atSiteItem.valid
				//% "Location"
				label: qsTrId("energydashboard_location")
				text: atSiteItem.value === 1
					//% "At home"
					? qsTrId("energydashboard_at_home")
					//% "Away"
					: qsTrId("energydashboard_away")
			}
		}
	}

	// ----- Chargers ----------------------------------------------------------
	Repeater {
		model: tile.energy.evChargers
		delegate: Column {
			id: charger

			required property string name
			required property string serviceUid

			width: tile.innerWidth
			spacing: 4

			PluginDataItem { id: statusItem; uid: charger.serviceUid + "/Status" }
			PluginDataItem { id: modeItem; uid: charger.serviceUid + "/Mode" }
			PluginDataItem { id: powerItem; uid: charger.serviceUid + "/Ac/Power" }
			PluginDataItem { id: sessionEnergyItem; uid: charger.serviceUid + "/Session/Energy" }

			PluginLabel {
				text: charger.name
				fontSize: PluginPalette.font_size_small
			}
			InfoRow {
				//% "Status"
				label: qsTrId("energydashboard_status")
				text: statusItem.valid ? tile._chargerStatus(statusItem.value) : "--"
				valueColor: statusItem.valid && statusItem.value === 2 ? PluginPalette.color_info : PluginPalette.color_font_primary
			}
			InfoRow {
				visible: modeItem.valid
				//% "Mode"
				label: qsTrId("energydashboard_mode")
				text: tile._chargerMode(modeItem.value)
			}
			InfoRow {
				//% "Power"
				label: qsTrId("energydashboard_power")
				value: powerItem.valid ? powerItem.value : NaN
				unit: PluginUnit.Watt
			}
			InfoRow {
				visible: sessionEnergyItem.valid
				//% "Session"
				label: qsTrId("energydashboard_session")
				value: sessionEnergyItem.valid ? sessionEnergyItem.value : NaN
				unit: PluginUnit.Energy_KiloWattHour
				decimals: 2
			}
		}
	}
}
