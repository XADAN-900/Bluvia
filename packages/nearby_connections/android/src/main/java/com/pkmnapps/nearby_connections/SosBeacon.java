package com.pkmnapps.nearby_connections;

import android.annotation.SuppressLint;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothManager;
import android.bluetooth.le.AdvertiseCallback;
import android.bluetooth.le.AdvertiseData;
import android.bluetooth.le.AdvertiseSettings;
import android.bluetooth.le.AdvertisingSet;
import android.bluetooth.le.AdvertisingSetCallback;
import android.bluetooth.le.AdvertisingSetParameters;
import android.bluetooth.le.BluetoothLeAdvertiser;
import android.bluetooth.le.BluetoothLeScanner;
import android.bluetooth.le.ScanCallback;
import android.bluetooth.le.ScanFilter;
import android.bluetooth.le.ScanResult;
import android.bluetooth.le.ScanSettings;
import android.content.Context;
import android.os.Build;
import android.util.Log;

import java.util.Collections;

/**
 * A distress signal that needs no connection. It is sent at the highest power
 * Android allows, once in the classic format every phone understands and, on
 * phones that have it, once more on Bluetooth 5's long range radio mode.
 */
@SuppressLint("MissingPermission")
class SosBeacon {
	interface Heard { void on(byte[] data, int rssi); }
	interface Started { void on(boolean ok); }

	private static final String TAG = "SosBeacon";
	private static final int COMPANY = 0xFFFF; // reserved for uses without a company id
	private static final byte[] MARK = {0x42, 0x56, 0x53};

	private final Heard heard;
	private BluetoothLeAdvertiser advertiser;
	private BluetoothLeScanner scanner;
	private AdvertiseCallback classic;
	private Object longRange; // AdvertisingSetCallback, missing before Android 8

	SosBeacon(Heard heard) {
		this.heard = heard;
	}

	private static BluetoothAdapter adapter(Context c) {
		BluetoothManager m = (BluetoothManager) c.getSystemService(Context.BLUETOOTH_SERVICE);
		BluetoothAdapter a = m == null ? null : m.getAdapter();
		return a != null && a.isEnabled() ? a : null;
	}

	void send(Context c, byte[] data, Started started) {
		silence();
		BluetoothAdapter a = adapter(c);
		advertiser = a == null ? null : a.getBluetoothLeAdvertiser();
		if (advertiser == null) {
			started.on(false);
			return;
		}
		AdvertiseData packet = new AdvertiseData.Builder().addManufacturerData(COMPANY, data).build();
		boolean extended = Build.VERSION.SDK_INT >= 26 && a.isLeCodedPhySupported() && a.isLeExtendedAdvertisingSupported();
		if (extended) sendLongRange(packet);
		classic = new AdvertiseCallback() {
			@Override
			public void onStartSuccess(AdvertiseSettings s) {
				started.on(true);
			}

			@Override
			public void onStartFailure(int code) {
				Log.e(TAG, "classic signal failed: " + code);
				silence();
				started.on(false);
			}
		};
		advertiser.startAdvertising(new AdvertiseSettings.Builder()
				.setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
				.setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
				.setConnectable(false)
				.setTimeout(0)
				.build(), packet, classic);
	}

	@androidx.annotation.RequiresApi(26)
	private void sendLongRange(AdvertiseData packet) {
		AdvertisingSetCallback cb = new AdvertisingSetCallback() {
			@Override
			public void onAdvertisingSetStarted(AdvertisingSet set, int txPower, int status) {
				Log.i(TAG, "long range signal: status " + status + ", " + txPower + " dBm");
			}
		};
		try {
			advertiser.startAdvertisingSet(new AdvertisingSetParameters.Builder()
					.setLegacyMode(false)
					.setConnectable(false)
					.setScannable(false)
					.setPrimaryPhy(BluetoothDevice.PHY_LE_CODED)
					.setSecondaryPhy(BluetoothDevice.PHY_LE_CODED)
					.setInterval(AdvertisingSetParameters.INTERVAL_MEDIUM)
					.setTxPowerLevel(AdvertisingSetParameters.TX_POWER_HIGH)
					.build(), packet, null, null, null, cb);
			longRange = cb;
		} catch (RuntimeException e) {
			Log.w(TAG, "long range signal not available", e);
		}
	}

	void silence() {
		if (advertiser == null) return;
		try {
			if (classic != null) advertiser.stopAdvertising(classic);
			if (longRange != null && Build.VERSION.SDK_INT >= 26) {
				advertiser.stopAdvertisingSet((AdvertisingSetCallback) longRange);
			}
		} catch (RuntimeException e) {
			Log.w(TAG, "stop", e); // Bluetooth is already off
		}
		classic = null;
		longRange = null;
		advertiser = null;
	}

	private final ScanCallback onScan = new ScanCallback() {
		@Override
		public void onScanResult(int type, ScanResult r) {
			if (r.getScanRecord() == null) return;
			byte[] d = r.getScanRecord().getManufacturerSpecificData(COMPANY);
			if (d != null) heard.on(d, r.getRssi());
		}

		@Override
		public void onScanFailed(int code) {
			Log.e(TAG, "listening failed: " + code);
		}
	};

	/** Filtered, so it costs little and goes on while the screen is off. */
	void listen(Context c, boolean on, boolean hard) {
		if (scanner != null) {
			try {
				scanner.stopScan(onScan);
			} catch (RuntimeException e) {
				Log.w(TAG, "stop listening", e);
			}
			scanner = null;
		}
		BluetoothAdapter a = on ? adapter(c) : null;
		if (a == null) return;
		scanner = a.getBluetoothLeScanner();
		if (scanner == null) return;
		ScanSettings.Builder s = new ScanSettings.Builder()
				.setScanMode(hard ? ScanSettings.SCAN_MODE_LOW_LATENCY : ScanSettings.SCAN_MODE_LOW_POWER)
				.setMatchMode(ScanSettings.MATCH_MODE_AGGRESSIVE);
		if (Build.VERSION.SDK_INT >= 26 && a.isLeCodedPhySupported()) {
			s.setLegacy(false).setPhy(ScanSettings.PHY_LE_ALL_SUPPORTED);
		}
		ScanFilter f = new ScanFilter.Builder()
				.setManufacturerData(COMPANY, MARK, new byte[]{-1, -1, -1}).build();
		scanner.startScan(Collections.singletonList(f), s.build(), onScan);
	}
}
