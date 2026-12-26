package com.pkmnapps.nearby_connections;

import android.annotation.SuppressLint;
import android.annotation.TargetApi;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothGatt;
import android.bluetooth.BluetoothGattCallback;
import android.bluetooth.BluetoothGattCharacteristic;
import android.bluetooth.BluetoothGattDescriptor;
import android.bluetooth.BluetoothGattServer;
import android.bluetooth.BluetoothGattServerCallback;
import android.bluetooth.BluetoothGattService;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothProfile;
import android.bluetooth.BluetoothStatusCodes;
import android.bluetooth.le.AdvertiseData;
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
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelUuid;
import android.os.SystemClock;
import android.util.Log;

import java.security.GeneralSecurityException;
import java.util.ArrayDeque;
import java.util.Collections;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * A link on Bluetooth 5's Coded PHY with the strongest error correction (S=8)
 * at the highest power Android allows. Everything below runs on the main
 * thread; Bluetooth's own callbacks are handed over in order.
 */
@SuppressLint("MissingPermission")
@TargetApi(26)
class LongRange {
	interface Events { void emit(Map<String, Object> event); }
	interface Done { void on(boolean ok); }

	private static final String TAG = "LongRange";
	private static final UUID SERVICE = UUID.fromString("7b1d0f6e-3c52-4a9e-9d0b-b1c7e2a54c01");
	private static final UUID TO_SERVER = UUID.fromString("7b1d0f6e-3c52-4a9e-9d0b-b1c7e2a54c02");
	private static final UUID TO_CLIENT = UUID.fromString("7b1d0f6e-3c52-4a9e-9d0b-b1c7e2a54c03");
	private static final UUID SWITCH = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb");
	private static final long LOST_AFTER = 25_000, STUCK_AFTER = 15_000, CONNECT_WITHIN = 25_000;

	private final Handler main = new Handler(Looper.getMainLooper());
	private final Events events;
	private final Map<String, Link> links = new HashMap<>();
	private final Map<String, BluetoothDevice> devices = new HashMap<>();
	private final Map<String, Long> seen = new HashMap<>();
	private final Map<String, Integer> serverMtu = new HashMap<>();
	private BluetoothLeAdvertiser advertiser;
	private AdvertisingSetCallback advertising;
	private BluetoothLeScanner scanner;
	private ScanCallback scanning;
	private BluetoothGattServer server;
	private BluetoothGattCharacteristic toClient;

	LongRange(Events events) {
		this.events = events;
	}

	private static class Packet {
		final byte[] bytes;
		final Done done; // on the last packet of a message

		Packet(byte[] bytes, Done done) {
			this.bytes = bytes;
			this.done = done;
		}
	}

	private static class Link {
		final String ep;
		final BluetoothDevice device;
		BluetoothGatt gatt; // null on the side that was called
		BluetoothGattCharacteristic toServer;
		LongPipe pipe;
		int mtu = 23;
		boolean busy;
		final ArrayDeque<Packet> queue = new ArrayDeque<>();
		Runnable watch;

		Link(String ep, BluetoothDevice device) {
			this.ep = ep;
			this.device = device;
		}
	}

	private void emit(String what, String ep, byte[] data) {
		Map<String, Object> e = new HashMap<>();
		e.put("method", "long." + what);
		e.put("ep", ep);
		if (data != null) e.put("data", data);
		events.emit(e);
	}

	private static BluetoothManager manager(Context c) {
		return (BluetoothManager) c.getSystemService(Context.BLUETOOTH_SERVICE);
	}

	/** Null when Bluetooth is off or the phone has no long range mode. */
	private static BluetoothAdapter adapter(Context c) {
		if (Build.VERSION.SDK_INT < 26 || manager(c) == null) return null;
		BluetoothAdapter a = manager(c).getAdapter();
		return a != null && a.isEnabled() && a.isLeCodedPhySupported() && a.isLeExtendedAdvertisingSupported() ? a : null;
	}

	// ---- being found ----

	boolean start(Context c, byte[] who) {
		hide();
		BluetoothAdapter a = adapter(c);
		if (a == null) return false;
		if (server == null && !openServer(c)) return false;
		advertiser = a.getBluetoothLeAdvertiser();
		if (advertiser == null) return false;
		byte[] body = new byte[who.length + 1];
		body[0] = 1;
		System.arraycopy(who, 0, body, 1, who.length);
		advertising = new AdvertisingSetCallback() {
			@Override
			public void onAdvertisingSetStarted(AdvertisingSet set, int power, int status) {
				Log.i(TAG, "visible: status " + status + ", " + power + " dBm");
			}
		};
		advertiser.startAdvertisingSet(new AdvertisingSetParameters.Builder()
				.setLegacyMode(false)
				.setConnectable(true)
				.setPrimaryPhy(BluetoothDevice.PHY_LE_CODED)
				.setSecondaryPhy(BluetoothDevice.PHY_LE_CODED)
				.setInterval(AdvertisingSetParameters.INTERVAL_MEDIUM)
				.setTxPowerLevel(AdvertisingSetParameters.TX_POWER_MAX)
				.build(), new AdvertiseData.Builder()
				.addServiceData(new ParcelUuid(SERVICE), body).build(), null, null, null, advertising);
		return true;
	}

	private void hide() {
		if (advertiser != null && advertising != null) {
			try {
				advertiser.stopAdvertisingSet(advertising);
			} catch (RuntimeException e) {
				Log.w(TAG, "hide", e); // Bluetooth is already off
			}
		}
		advertiser = null;
		advertising = null;
	}

	boolean stop() {
		hide();
		stopLooking();
		for (Link l : new java.util.ArrayList<>(links.values())) close(l, false);
		if (server != null) {
			try {
				server.close();
			} catch (RuntimeException e) {
				Log.w(TAG, "close", e);
			}
		}
		server = null;
		serverMtu.clear();
		return true;
	}

	// ---- finding ----

	boolean look(Context c, boolean on) {
		stopLooking();
		BluetoothAdapter a = on ? adapter(c) : null;
		if (a == null) return !on;
		scanner = a.getBluetoothLeScanner();
		if (scanner == null) return false;
		scanning = new ScanCallback() {
			@Override
			public void onScanResult(int type, ScanResult r) {
				if (scanning != this || r.getScanRecord() == null) return;
				byte[] d = r.getScanRecord().getServiceData(new ParcelUuid(SERVICE));
				if (d == null || d.length < 13) return;
				String ep = r.getDevice().getAddress();
				devices.put(ep, r.getDevice());
				if (seen.put(ep, SystemClock.elapsedRealtime()) == null) {
					emit("found", ep, java.util.Arrays.copyOfRange(d, 1, d.length));
				}
			}

			@Override
			public void onScanFailed(int code) {
				Log.w(TAG, "scan failed: " + code);
			}
		};
		// The usual radio covers the usual range; this one spends all its time on the far one.
		scanner.startScan(Collections.singletonList(new ScanFilter.Builder()
				.setServiceData(new ParcelUuid(SERVICE), new byte[]{1}, new byte[]{-1}).build()),
				new ScanSettings.Builder()
						.setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
						.setMatchMode(ScanSettings.MATCH_MODE_AGGRESSIVE)
						.setLegacy(false)
						.setPhy(BluetoothDevice.PHY_LE_CODED)
						.build(), scanning);
		main.postDelayed(sweep, 5000);
		return true;
	}

	private final Runnable sweep = new Runnable() {
		@Override
		public void run() {
			long now = SystemClock.elapsedRealtime();
			for (Iterator<Map.Entry<String, Long>> i = seen.entrySet().iterator(); i.hasNext(); ) {
				Map.Entry<String, Long> e = i.next();
				if (now - e.getValue() < LOST_AFTER) continue;
				i.remove();
				emit("lost", e.getKey(), null);
			}
			main.postDelayed(this, 5000);
		}
	};

	private void stopLooking() {
		main.removeCallbacks(sweep);
		if (scanner != null && scanning != null) {
			try {
				scanner.stopScan(scanning);
			} catch (RuntimeException e) {
				Log.w(TAG, "stop scan", e);
			}
		}
		scanner = null;
		scanning = null;
		seen.clear();
	}

	// ---- calling ----

	boolean connect(Context c, String ep) {
		BluetoothDevice d = devices.get(ep);
		if (d == null || adapter(c) == null || links.containsKey(ep)) return false;
		Link l = new Link(ep, d);
		links.put(ep, l);
		l.gatt = d.connectGatt(c, false, new Client(l), BluetoothDevice.TRANSPORT_LE, BluetoothDevice.PHY_LE_CODED_MASK, main);
		if (l.gatt == null) {
			links.remove(ep);
			return false;
		}
		watch(l, CONNECT_WITHIN);
		return true;
	}

	boolean disconnect(String ep) {
		Link l = links.get(ep);
		if (l != null) close(l, false);
		return true;
	}

	private void watch(Link l, long within) {
		if (l.watch != null) main.removeCallbacks(l.watch);
		l.watch = null;
		if (within == 0) return;
		l.watch = () -> {
			Log.w(TAG, "no answer from " + l.ep);
			close(l, true);
		};
		main.postDelayed(l.watch, within);
	}

	private void close(Link l, boolean tell) {
		if (links.get(l.ep) != l) return;
		links.remove(l.ep);
		watch(l, 0);
		try {
			if (l.gatt != null) {
				l.gatt.disconnect();
				l.gatt.close();
			} else if (server != null) {
				server.cancelConnection(l.device);
			}
		} catch (RuntimeException e) {
			Log.w(TAG, "close", e);
		}
		for (Packet p : l.queue) if (p.done != null) p.done.on(false);
		l.queue.clear();
		if (tell) emit("down", l.ep, null);
	}

	private final class Client extends BluetoothGattCallback {
		private final Link l;

		Client(Link l) {
			this.l = l;
		}

		private void failed(String step, int status) {
			Log.w(TAG, step + " failed: " + status);
			close(l, true);
		}

		@Override
		public void onConnectionStateChange(BluetoothGatt g, int status, int state) {
			main.post(() -> {
				if (state != BluetoothProfile.STATE_CONNECTED || status != BluetoothGatt.GATT_SUCCESS) {
					failed("connection", status);
					return;
				}
				if (links.get(l.ep) != l) return;
				g.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH);
				g.setPreferredPhy(BluetoothDevice.PHY_LE_CODED_MASK, BluetoothDevice.PHY_LE_CODED_MASK, BluetoothDevice.PHY_OPTION_S8);
				if (!g.requestMtu(517)) failed("mtu", -1);
			});
		}

		@Override
		public void onMtuChanged(BluetoothGatt g, int mtu, int status) {
			main.post(() -> {
				if (links.get(l.ep) != l || l.toServer != null) return;
				if (status == BluetoothGatt.GATT_SUCCESS) l.mtu = mtu;
				if (!g.discoverServices()) failed("services", -1);
			});
		}

		@Override
		public void onServicesDiscovered(BluetoothGatt g, int status) {
			main.post(() -> {
				if (links.get(l.ep) != l) return;
				BluetoothGattService s = g.getService(SERVICE);
				BluetoothGattCharacteristic in = s == null ? null : s.getCharacteristic(TO_CLIENT);
				BluetoothGattDescriptor d = in == null ? null : in.getDescriptor(SWITCH);
				if (d == null) {
					failed("service", status);
					return;
				}
				l.toServer = s.getCharacteristic(TO_SERVER);
				g.setCharacteristicNotification(in, true);
				boolean ok;
				if (Build.VERSION.SDK_INT >= 33) {
					ok = g.writeDescriptor(d, BluetoothGattDescriptor.ENABLE_INDICATION_VALUE) == BluetoothStatusCodes.SUCCESS;
				} else {
					d.setValue(BluetoothGattDescriptor.ENABLE_INDICATION_VALUE);
					ok = g.writeDescriptor(d);
				}
				if (!ok) failed("switch", -1);
			});
		}

		@Override
		public void onDescriptorWrite(BluetoothGatt g, BluetoothGattDescriptor d, int status) {
			main.post(() -> {
				if (links.get(l.ep) != l) return;
				if (status != BluetoothGatt.GATT_SUCCESS) failed("switch", status);
				else greet(l, true);
			});
		}

		@Override
		public void onCharacteristicWrite(BluetoothGatt g, BluetoothGattCharacteristic ch, int status) {
			main.post(() -> sent(l, status));
		}

		@Override // before Android 13
		public void onCharacteristicChanged(BluetoothGatt g, BluetoothGattCharacteristic ch) {
			byte[] v = ch.getValue().clone();
			main.post(() -> arrived(l, v));
		}

		@Override // from Android 13 on
		public void onCharacteristicChanged(BluetoothGatt g, BluetoothGattCharacteristic ch, byte[] v) {
			main.post(() -> arrived(l, v));
		}
	}

	// ---- being called ----

	private boolean openServer(Context c) {
		server = manager(c).openGattServer(c, new Server());
		if (server == null) return false;
		BluetoothGattService s = new BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY);
		s.addCharacteristic(new BluetoothGattCharacteristic(TO_SERVER,
				BluetoothGattCharacteristic.PROPERTY_WRITE, BluetoothGattCharacteristic.PERMISSION_WRITE));
		toClient = new BluetoothGattCharacteristic(TO_CLIENT, BluetoothGattCharacteristic.PROPERTY_INDICATE, 0);
		toClient.addDescriptor(new BluetoothGattDescriptor(SWITCH,
				BluetoothGattDescriptor.PERMISSION_READ | BluetoothGattDescriptor.PERMISSION_WRITE));
		s.addCharacteristic(toClient);
		return server.addService(s);
	}

	/** Also hears about connections that belong to others; only those that flip our switch are ours. */
	private final class Server extends BluetoothGattServerCallback {
		@Override
		public void onConnectionStateChange(BluetoothDevice d, int status, int state) {
			if (state != BluetoothProfile.STATE_DISCONNECTED) return;
			main.post(() -> {
				serverMtu.remove(d.getAddress());
				Link l = links.get(d.getAddress());
				if (l != null && l.gatt == null) close(l, true);
			});
		}

		@Override
		public void onMtuChanged(BluetoothDevice d, int mtu) {
			main.post(() -> {
				serverMtu.put(d.getAddress(), mtu);
				Link l = links.get(d.getAddress());
				if (l != null && l.gatt == null) l.mtu = mtu;
			});
		}

		@Override
		public void onDescriptorWriteRequest(BluetoothDevice d, int id, BluetoothGattDescriptor what, boolean prepared,
											 boolean answer, int offset, byte[] v) {
			main.post(() -> {
				if (server == null) return;
				if (answer) server.sendResponse(d, id, BluetoothGatt.GATT_SUCCESS, offset, v);
				if (v == null || v.length == 0 || v[0] == 0) return;
				Link old = links.get(d.getAddress());
				if (old != null) {
					if (old.gatt == null) return;
					close(old, true); // both called at once; the one that got through counts
				}
				Link l = new Link(d.getAddress(), d);
				Integer mtu = serverMtu.get(l.ep);
				if (mtu != null) l.mtu = mtu;
				links.put(l.ep, l);
				server.setPreferredPhy(d, BluetoothDevice.PHY_LE_CODED_MASK, BluetoothDevice.PHY_LE_CODED_MASK, BluetoothDevice.PHY_OPTION_S8);
				greet(l, false);
			});
		}

		@Override
		public void onCharacteristicWriteRequest(BluetoothDevice d, int id, BluetoothGattCharacteristic ch, boolean prepared,
												 boolean answer, int offset, byte[] v) {
			main.post(() -> {
				if (server == null) return;
				Link l = links.get(d.getAddress());
				boolean ok = l != null && !prepared && offset == 0 && v != null;
				if (answer) server.sendResponse(d, id, ok ? BluetoothGatt.GATT_SUCCESS : BluetoothGatt.GATT_FAILURE, offset, null);
				if (ok) arrived(l, v);
			});
		}

		@Override
		public void onNotificationSent(BluetoothDevice d, int status) {
			main.post(() -> {
				Link l = links.get(d.getAddress());
				if (l != null && l.gatt == null) sent(l, status);
			});
		}
	}

	// ---- the link itself ----

	private void greet(Link l, boolean client) {
		try {
			l.pipe = new LongPipe(client);
			watch(l, STUCK_AFTER);
			enqueue(l, l.pipe.hello(), null);
		} catch (GeneralSecurityException e) {
			Log.e(TAG, "keys", e);
			close(l, true);
		}
	}

	void send(String ep, byte[] message, Done done) {
		Link l = links.get(ep);
		if (l == null || l.pipe == null || !l.pipe.isOpen()) {
			done.on(false);
			return;
		}
		try {
			enqueue(l, l.pipe.seal(message), done);
		} catch (GeneralSecurityException e) {
			Log.e(TAG, "seal", e);
			done.on(false);
			close(l, true);
		}
	}

	private void enqueue(Link l, byte[] message, Done done) {
		List<byte[]> parts = LongPipe.split(message, Math.min(l.mtu - 3, 500));
		for (int i = 0; i < parts.size(); i++) {
			l.queue.add(new Packet(parts.get(i), i == parts.size() - 1 ? done : null));
		}
		next(l, 0);
	}

	/** One packet at a time: the next goes when the other phone has confirmed this one. */
	private void next(Link l, int tries) {
		if (l.busy || links.get(l.ep) != l) return;
		Packet p = l.queue.peek();
		if (p == null) return;
		if (write(l, p.bytes)) {
			l.busy = true;
			watch(l, STUCK_AFTER);
		} else if (tries < 60) {
			main.postDelayed(() -> next(l, tries + 1), 50); // Android is still busy with another step
		} else {
			close(l, true);
		}
	}

	private boolean write(Link l, byte[] v) {
		if (l.gatt == null) {
			if (server == null) return false;
			if (Build.VERSION.SDK_INT >= 33) {
				return server.notifyCharacteristicChanged(l.device, toClient, true, v) == BluetoothStatusCodes.SUCCESS;
			}
			toClient.setValue(v);
			return server.notifyCharacteristicChanged(l.device, toClient, true);
		}
		if (Build.VERSION.SDK_INT >= 33) {
			return l.gatt.writeCharacteristic(l.toServer, v, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == BluetoothStatusCodes.SUCCESS;
		}
		l.toServer.setWriteType(BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT);
		l.toServer.setValue(v);
		return l.gatt.writeCharacteristic(l.toServer);
	}

	private void sent(Link l, int status) {
		if (links.get(l.ep) != l || !l.busy) return;
		l.busy = false;
		if (status != BluetoothGatt.GATT_SUCCESS) {
			Log.w(TAG, "packet failed: " + status);
			close(l, true);
			return;
		}
		if (l.pipe.isOpen()) watch(l, 0);
		Packet p = l.queue.poll();
		if (p != null && p.done != null) p.done.on(true);
		next(l, 0);
	}

	private void arrived(Link l, byte[] packet) {
		if (links.get(l.ep) != l || l.pipe == null) return;
		try {
			boolean wasOpen = l.pipe.isOpen();
			byte[] message = l.pipe.receive(packet);
			if (message == null) return;
			if (wasOpen) {
				emit("data", l.ep, message);
			} else {
				if (!l.busy) watch(l, 0);
				emit("up", l.ep, null);
			}
		} catch (GeneralSecurityException | RuntimeException e) {
			Log.w(TAG, "damaged message", e);
			close(l, true);
		}
	}
}
