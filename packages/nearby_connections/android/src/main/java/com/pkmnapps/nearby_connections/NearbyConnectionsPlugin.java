package com.pkmnapps.nearby_connections;

import android.app.Activity;
import android.util.Log;
import android.os.Build.VERSION;
import android.os.Build.VERSION_CODES;
import android.net.Uri;

import androidx.annotation.NonNull;

import com.google.android.gms.nearby.Nearby;
import com.google.android.gms.nearby.connection.AdvertisingOptions;
import com.google.android.gms.nearby.connection.ConnectionInfo;
import com.google.android.gms.nearby.connection.ConnectionLifecycleCallback;
import com.google.android.gms.nearby.connection.ConnectionResolution;
import com.google.android.gms.nearby.connection.ConnectionsStatusCodes;
import com.google.android.gms.nearby.connection.DiscoveredEndpointInfo;
import com.google.android.gms.nearby.connection.DiscoveryOptions;
import com.google.android.gms.nearby.connection.EndpointDiscoveryCallback;
import com.google.android.gms.nearby.connection.Payload;
import com.google.android.gms.nearby.connection.PayloadCallback;
import com.google.android.gms.nearby.connection.PayloadTransferUpdate;
import com.google.android.gms.nearby.connection.Strategy;
import com.google.android.gms.tasks.OnFailureListener;
import com.google.android.gms.tasks.OnSuccessListener;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.FileOutputStream;
import java.util.HashMap;
import java.util.Map;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;
import io.flutter.plugin.common.EventChannel;

/**
 * NearbyConnectionsPlugin
 */
public class NearbyConnectionsPlugin implements MethodCallHandler, FlutterPlugin, ActivityAware {
	private Activity activity;
	private final LongRange longRange = new LongRange(NearbyConnectionsPlugin::emit);

	/** The far link is an extra; whatever goes wrong there must not hurt the rest. */
	private static boolean far(java.util.concurrent.Callable<Boolean> step) {
		try {
			return step.call();
		} catch (Exception e) {
			Log.w("nearby_connections", "long range", e);
			return false;
		}
	}
	private final java.util.concurrent.ExecutorService io = java.util.concurrent.Executors.newSingleThreadExecutor();
	private final android.os.Handler main = new android.os.Handler(android.os.Looper.getMainLooper());
	private static final String SERVICE_ID = "com.pkmnapps.nearby_connections";
	private static MethodChannel channel;
	private static EventChannel eventChannel;
	private static EventChannel.EventSink eventSink;
	private NearbyConnectionsPlugin(Activity activity) {
		this.activity = activity;
	}

	public NearbyConnectionsPlugin() {
	}

	@Override
	public void onMethodCall(MethodCall call, final Result result) {

		switch (call.method) {
			case "copyFileAndDeleteOriginal":
				String sourceUri = (String) call.argument("sourceUri");
				String destinationFilepath = (String) call.argument("destinationFilepath");

				final Uri uri = Uri.parse(sourceUri);
				final android.content.ContentResolver resolver = activity.getApplicationContext().getContentResolver();
				// Copy away from the main thread so large files never freeze the UI.
				io.execute(() -> {
					boolean ok = false;
					try {
						copyStream(resolver.openInputStream(uri), new FileOutputStream(new File(destinationFilepath)));
						ok = true;
						if ("content".equals(uri.getScheme())) resolver.delete(uri, null, null);
						else if (uri.getPath() != null) new File(uri.getPath()).delete();
					} catch (Exception e) {
						Log.e("nearby_connections", "copy failed", e);
					}
					final boolean copied = ok;
					main.post(() -> result.success(copied));
				});
				break;
			case "keep.save":
				Keepsake.save(activity.getApplicationContext(), call.arguments(), result::success);
				break;
			case "keep.load":
				Keepsake.load(activity.getApplicationContext(), result::success);
				break;
			case "long.start":
				result.success(far(() -> longRange.start(activity.getApplicationContext(), call.argument("data"))));
				break;
			case "long.stop":
				result.success(far(() -> longRange.stop()));
				break;
			case "long.look":
				result.success(far(() -> longRange.look(activity.getApplicationContext(), Boolean.TRUE.equals(call.argument("on")))));
				break;
			case "long.connect":
				result.success(far(() -> longRange.connect(activity.getApplicationContext(), call.argument("ep"))));
				break;
			case "long.disconnect":
				result.success(far(() -> longRange.disconnect(call.argument("ep"))));
				break;
			case "long.send":
				longRange.send(call.argument("ep"), call.argument("bytes"), result::success);
				break;
			case "enableBluetooth":
				try {
					activity.startActivity(new android.content.Intent(android.bluetooth.BluetoothAdapter.ACTION_REQUEST_ENABLE));
				} catch (Exception e) {
					Log.w("nearby_connections", "no Bluetooth prompt", e);
					activity.startActivity(new android.content.Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS));
				}
				result.success(null);
				break;
			case "sdkInt":
				result.success(VERSION.SDK_INT);
				break;
			case "stopAdvertising":
				Nearby.getConnectionsClient(activity).stopAdvertising();
				result.success(null);
				break;
			case "stopDiscovery":
				Nearby.getConnectionsClient(activity).stopDiscovery();
				result.success(null);
				break;
			case "startAdvertising": {
				String userNickName = (String) call.argument("userNickName");
				int strategy = (int) call.argument("strategy");
				String serviceId = (String) call.argument("serviceId");

				assert userNickName != null;
				if (serviceId == null || serviceId == "")
					serviceId = SERVICE_ID;

				AdvertisingOptions advertisingOptions = new AdvertisingOptions.Builder()
						.setStrategy(getStrategy(strategy)).setLowPower(false).build();

				Nearby.getConnectionsClient(activity).startAdvertising(userNickName, serviceId,
								advertConnectionLifecycleCallback, advertisingOptions)
						.addOnSuccessListener(new OnSuccessListener<Void>() {
							@Override
							public void onSuccess(Void aVoid) {
								result.success(true);
							}
						}).addOnFailureListener(new OnFailureListener() {
							@Override
							public void onFailure(@NonNull Exception e) {
								result.error("Failure", e.getMessage(), null);
							}
						});
				break;
			}
			case "startDiscovery": {
				String userNickName = (String) call.argument("userNickName");
				int strategy = (int) call.argument("strategy");
				String serviceId = (String) call.argument("serviceId");

				assert userNickName != null;
				if (serviceId == null || serviceId == "")
					serviceId = SERVICE_ID;

				DiscoveryOptions discoveryOptions = new DiscoveryOptions.Builder().setStrategy(getStrategy(strategy)).setLowPower(false)
						.build();
				Nearby.getConnectionsClient(activity)
						.startDiscovery(serviceId, endpointDiscoveryCallback, discoveryOptions)
						.addOnSuccessListener(new OnSuccessListener<Void>() {
							@Override
							public void onSuccess(Void aVoid) {
								result.success(true);
							}
						}).addOnFailureListener(new OnFailureListener() {
							@Override
							public void onFailure(@NonNull Exception e) {
								result.error("Failure", e.getMessage(), null);
							}
						});
				break;
			}
			case "stopAllEndpoints":
				Nearby.getConnectionsClient(activity).stopAllEndpoints();
				result.success(null);
				break;
			case "disconnectFromEndpoint": {
				String endpointId = call.argument("endpointId");
				assert endpointId != null;
				Nearby.getConnectionsClient(activity).disconnectFromEndpoint(endpointId);
				result.success(null);
				break;
			}
			case "requestConnection": {
				String userNickName = (String) call.argument("userNickName");
				String endpointId = (String) call.argument("endpointId");

				assert userNickName != null;
				assert endpointId != null;
				Nearby.getConnectionsClient(activity)
						.requestConnection(userNickName, endpointId, discoverConnectionLifecycleCallback,
								new com.google.android.gms.nearby.connection.ConnectionOptions.Builder().setLowPower(false).build())
						.addOnSuccessListener(new OnSuccessListener<Void>() {
							@Override
							public void onSuccess(Void aVoid) {
								result.success(true);
							}
						}).addOnFailureListener(new OnFailureListener() {
							@Override
							public void onFailure(@NonNull Exception e) {
								result.error("Failure", e.getMessage(), null);
							}
						});
				break;
			}
			case "acceptConnection": {
				String endpointId = (String) call.argument("endpointId");

				assert endpointId != null;
				Nearby.getConnectionsClient(activity).acceptConnection(endpointId, payloadCallback)
						.addOnSuccessListener(new OnSuccessListener<Void>() {
							@Override
							public void onSuccess(Void aVoid) {
								result.success(true);
							}
						}).addOnFailureListener(new OnFailureListener() {
							@Override
							public void onFailure(@NonNull Exception e) {
								result.error("Failure", e.getMessage(), null);
							}
						});
				break;
			}
			case "rejectConnection": {
				String endpointId = (String) call.argument("endpointId");

				assert endpointId != null;
				Nearby.getConnectionsClient(activity).rejectConnection(endpointId)
						.addOnSuccessListener(new OnSuccessListener<Void>() {
							@Override
							public void onSuccess(Void aVoid) {
								result.success(true);
							}
						}).addOnFailureListener(new OnFailureListener() {
							@Override
							public void onFailure(@NonNull Exception e) {
								result.error("Failure", e.getMessage(), null);
							}
						});
				break;
			}
			case "sendPayload": {
				String endpointId = (String) call.argument("endpointId");
				byte[] bytes = call.argument("bytes");

				assert endpointId != null;
				assert bytes != null;
				Nearby.getConnectionsClient(activity).sendPayload(endpointId, Payload.fromBytes(bytes));
				result.success(true);
				break;
			}
			case "sendFilePayload": {
				String endpointId = (String) call.argument("endpointId");
				String filePath = (String) call.argument("filePath");

				assert endpointId != null;
				assert filePath != null;

				try {
					File file = new File(filePath);

					Payload filePayload = Payload.fromFile(file);
					Nearby.getConnectionsClient(activity).sendPayload(endpointId, filePayload);
					result.success(filePayload.getId()); // return payload id to dart
				} catch (FileNotFoundException e) {
					Log.e("nearby_connections", "File not found", e);
					result.error("Failure", e.getMessage(), null);
					return;
				}
				break;
			}
			case "cancelPayload": {
				String payloadId = (String) call.argument("payloadId");
				assert payloadId != null;
				Nearby.getConnectionsClient(activity).cancelPayload(Long.parseLong(payloadId));
				result.success(null);
				break;
			}
			default:
				result.notImplemented();
		}
	}

	private final ConnectionLifecycleCallback advertConnectionLifecycleCallback = new ConnectionLifecycleCallback() {
		@Override
		public void onConnectionInitiated(@NonNull String endpointId, @NonNull ConnectionInfo connectionInfo) {
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);
			args.put("endpointName", connectionInfo.getEndpointName());
			args.put("authenticationToken", connectionInfo.getAuthenticationToken());
			args.put("isIncomingConnection", connectionInfo.isIncomingConnection());

			args.put("method", "ad.onConnectionInitiated");
			emit(args);
		}

		@Override
		public void onConnectionResult(@NonNull String endpointId, @NonNull ConnectionResolution connectionResolution) {
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);
			int statusCode = 2;
			switch (connectionResolution.getStatus().getStatusCode()) {
				case ConnectionsStatusCodes.STATUS_OK:
					statusCode = 0;
					// We're connected! Can now start sending and receiving data.
					break;
				case ConnectionsStatusCodes.STATUS_CONNECTION_REJECTED:
					statusCode = 1;
					// The connection was rejected by one or both sides.
					break;
				case ConnectionsStatusCodes.STATUS_ERROR:
					statusCode = 2;
					// The connection broke before it was able to be accepted.
					break;
				default:
					// Unknown status code
			}
			args.put("statusCode", statusCode);
			args.put("method", "ad.onConnectionResult");
			emit(args);
		}

		@Override
		public void onDisconnected(@NonNull String endpointId) {
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);

			args.put("method", "ad.onDisconnected");
			emit(args);
		}
	};

	private final ConnectionLifecycleCallback discoverConnectionLifecycleCallback = new ConnectionLifecycleCallback() {
		@Override
		public void onConnectionInitiated(@NonNull String endpointId, @NonNull ConnectionInfo connectionInfo) {
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);
			args.put("endpointName", connectionInfo.getEndpointName());
			args.put("authenticationToken", connectionInfo.getAuthenticationToken());
			args.put("isIncomingConnection", connectionInfo.isIncomingConnection());

			args.put("method", "dis.onConnectionInitiated");
			emit(args);
		}

		@Override
		public void onConnectionResult(@NonNull String endpointId, @NonNull ConnectionResolution connectionResolution) {
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);
			int statusCode = 2;
			switch (connectionResolution.getStatus().getStatusCode()) {
				case ConnectionsStatusCodes.STATUS_OK:
					statusCode = 0;
					// We're connected! Can now start sending and receiving data.
					break;
				case ConnectionsStatusCodes.STATUS_CONNECTION_REJECTED:
					statusCode = 1;
					// The connection was rejected by one or both sides.
					break;
				case ConnectionsStatusCodes.STATUS_ERROR:
					statusCode = 2;
					// The connection broke before it was able to be accepted.
					break;
				default:
					// Unknown status code
			}
			args.put("statusCode", statusCode);

			args.put("method", "dis.onConnectionResult");
			emit(args);
		}

		@Override
		public void onDisconnected(@NonNull String endpointId) {
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);

			args.put("method","dis.onDisconnected");
			emit(args);
		}
	};

	private final PayloadCallback payloadCallback = new PayloadCallback() {
		@Override
		public void onPayloadReceived(@NonNull String endpointId, @NonNull Payload payload) {
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);
			args.put("payloadId", payload.getId());
			args.put("type", payload.getType());

			if (payload.getType() == Payload.Type.BYTES) {
				byte[] bytes = payload.asBytes();
				assert bytes != null;
				args.put("bytes", bytes);
			} else if (payload.getType() == Payload.Type.FILE) {
				Uri fileUri = payload.asFile().asUri();
				if (fileUri != null) args.put("uri", fileUri.toString());
				if (VERSION.SDK_INT < VERSION_CODES.Q) {
					// This is deprecated and only available on Android 10 and below.
					args.put("filePath", payload.asFile().asJavaFile().getAbsolutePath());
				}
			}


			args.put("method","onPayloadReceived");
			emit(args);
		}

		@Override
		public void onPayloadTransferUpdate(@NonNull String endpointId,
											@NonNull PayloadTransferUpdate payloadTransferUpdate) {
			// required for files and streams
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);
			args.put("payloadId", payloadTransferUpdate.getPayloadId());
			args.put("status", payloadTransferUpdate.getStatus());
			args.put("bytesTransferred", payloadTransferUpdate.getBytesTransferred());
			args.put("totalBytes", payloadTransferUpdate.getTotalBytes());

			args.put("method","onPayloadTransferUpdate");
			emit(args);
		}
	};

	private final EndpointDiscoveryCallback endpointDiscoveryCallback = new EndpointDiscoveryCallback() {
		@Override
		public void onEndpointFound(@NonNull String endpointId,
									@NonNull DiscoveredEndpointInfo discoveredEndpointInfo) {
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);
			args.put("endpointName", discoveredEndpointInfo.getEndpointName());
			args.put("serviceId", discoveredEndpointInfo.getServiceId());

			args.put("method","dis.onEndpointFound");
			emit(args);
		}

		@Override
		public void onEndpointLost(@NonNull String endpointId) {
			Map<String, Object> args = new HashMap<>();
			args.put("endpointId", endpointId);

			args.put("method","dis.onEndpointLost");
			emit(args);
		}
	};

	private static void emit(Map<String, Object> args) {
		if (eventSink != null) eventSink.success(args);
	}

	private Strategy getStrategy(int strategy) {
		switch (strategy) {
			case 0:
				return Strategy.P2P_CLUSTER;
			case 1:
				return Strategy.P2P_STAR;
			case 2:
				return Strategy.P2P_POINT_TO_POINT;
			default:
				return Strategy.P2P_CLUSTER;
		}
	}

	@Override
	public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
		channel = new MethodChannel(binding.getBinaryMessenger(), "nearby_connections");
		channel.setMethodCallHandler(this);
		eventChannel=new EventChannel(binding.getBinaryMessenger(), "nearby_connections/events");
		eventChannel.setStreamHandler(
				new EventChannel.StreamHandler() {
					@Override
					public void onListen(Object arguments, EventChannel.EventSink events) {
						eventSink=events;
					}
					@Override
					public void onCancel(Object arguments) {
						eventSink=null;
					}
				});
	}

	@Override
	public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
		far(() -> longRange.stop());
	}

	@Override
	public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
		this.activity = binding.getActivity();
	}

	@Override
	public void onDetachedFromActivity() {
	}

	@Override
	public void onDetachedFromActivityForConfigChanges() {
	}

	@Override
	public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
		this.activity = binding.getActivity();
	}

	/** Copies a stream from one location to another. */
	private static void copyStream(InputStream in, OutputStream out) throws IOException {
		try {
			byte[] buffer = new byte[65536];
			int read;
			while ((read = in.read(buffer)) != -1) {
				out.write(buffer, 0, read);
			}
			out.flush();
		} finally {
			in.close();
			out.close();
		}
	}
}