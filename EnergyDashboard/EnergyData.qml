/*
** EnergyData — the live system values shared by the flow diagram and tiles.
**
** Everything comes from the `system` service (dbus-systemcalc), plus the EV
** chargers, EVs and meteo sensors found with PluginDeviceModel, so nothing is
** tied to one installation's device instances.
**
** Sign conventions (W):
**   solarPower    >= 0
**   gridPower     > 0 import from grid, < 0 export
**   batteryPower  > 0 charging, < 0 discharging
**   evPower       >= 0 sum of all EV chargers
**   housePower    AC consumption minus EV charging (systemcalc counts an EV
**                 charger on AC-in or AC-out as consumption)
*/

import QtQuick
import Victron.GuiPlugins

Item {
	id: root

	// ----- Solar: AC-coupled PV (all positions) + DC PV ---------------------
	readonly property bool solarValid: pvOnOutput.valid || pvOnGrid.valid || pvOnGenset.valid || dcPv.valid
	readonly property real solarPower: pvOnOutput.total + pvOnGrid.total + pvOnGenset.total
		+ (dcPv.valid ? dcPv.value : 0)

	PhaseSum { id: pvOnOutput; prefix: "/Ac/PvOnOutput" }
	PhaseSum { id: pvOnGrid; prefix: "/Ac/PvOnGrid" }
	PhaseSum { id: pvOnGenset; prefix: "/Ac/PvOnGenset" }
	PluginDataItem { id: dcPv; serviceType: "system"; path: "/Dc/Pv/Power" }

	// ----- Grid --------------------------------------------------------------
	readonly property bool gridValid: grid.valid
	readonly property real gridPower: grid.total

	PhaseSum { id: grid; prefix: "/Ac/Grid" }

	// ----- Battery -----------------------------------------------------------
	readonly property bool batteryValid: batterySocItem.valid || batteryPowerItem.valid
	readonly property real batteryPower: batteryPowerItem.valid ? batteryPowerItem.value : 0
	readonly property real batterySocValue: batterySocItem.valid ? batterySocItem.value : NaN
	readonly property alias batterySoc: batterySocItem
	readonly property alias batteryVoltage: batteryVoltageItem
	readonly property alias batteryTemperature: batteryTemperatureItem
	readonly property alias batteryTimeToGo: batteryTimeToGoItem

	PluginDataItem { id: batterySocItem; serviceType: "system"; path: "/Dc/Battery/Soc" }
	PluginDataItem { id: batteryPowerItem; serviceType: "system"; path: "/Dc/Battery/Power" }
	PluginDataItem { id: batteryVoltageItem; serviceType: "system"; path: "/Dc/Battery/Voltage" }
	PluginDataItem { id: batteryTemperatureItem; serviceType: "system"; path: "/Dc/Battery/Temperature" }
	PluginDataItem { id: batteryTimeToGoItem; serviceType: "system"; path: "/Dc/Battery/TimeToGo" }

	// ----- EV chargers -------------------------------------------------------
	readonly property alias evChargers: evChargersModel
	readonly property real evPower: {
		var sum = 0
		for (var i = 0; i < evChargerPowers.count; ++i) {
			var item = evChargerPowers.itemAt(i)
			if (item && item.power.valid)
				sum += Math.max(0, item.power.value)
		}
		return sum
	}

	PluginDeviceModel {
		id: evChargersModel
		serviceTypes: ["evcharger"]
	}

	Repeater {
		id: evChargerPowers
		model: evChargersModel
		delegate: Item {
			id: evChargerDelegate
			required property string serviceUid
			readonly property PluginDataItem power: PluginDataItem {
				uid: evChargerDelegate.serviceUid + "/Ac/Power"
			}
		}
	}

	// ----- Electric vehicles -------------------------------------------------
	// Only vehicles that report a state of charge (an EV entry without data,
	// e.g. a car whose cloud link is down, is left out).
	readonly property alias vehicles: vehiclesModel

	PluginDeviceModel {
		id: vehiclesModel
		serviceTypes: ["ev"]
		requiredPaths: ["Soc"]
	}

	// ----- Meteo sensors (SolarSense 750) -------------------------------------
	readonly property alias meteoSensors: meteoSensorsModel

	PluginDeviceModel {
		id: meteoSensorsModel
		serviceTypes: ["meteo"]
	}

	// ----- House -------------------------------------------------------------
	readonly property bool houseValid: consumption.valid
	readonly property real housePower: Math.max(0, consumption.total - evPower)

	PhaseSum { id: consumption; prefix: "/Ac/Consumption" }
}
