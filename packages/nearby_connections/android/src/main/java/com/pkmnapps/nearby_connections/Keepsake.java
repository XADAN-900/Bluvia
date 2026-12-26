package com.pkmnapps.nearby_connections;

import android.content.Context;
import android.util.Log;

import com.google.android.gms.auth.blockstore.Blockstore;
import com.google.android.gms.auth.blockstore.BlockstoreClient;
import com.google.android.gms.auth.blockstore.DeleteBytesRequest;
import com.google.android.gms.auth.blockstore.RetrieveBytesRequest;
import com.google.android.gms.auth.blockstore.RetrieveBytesResponse;
import com.google.android.gms.auth.blockstore.StoreBytesData;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.tasks.Tasks;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Google's Block Store: data that is still there after the app was removed and installed again. */
class Keepsake {
	interface Saved { void on(boolean ok); }
	interface Loaded { void on(Map<String, byte[]> pieces); }

	private static final String TAG = "Keepsake";

	static void save(Context c, Map<String, byte[]> pieces, Saved done) {
		BlockstoreClient store = Blockstore.getClient(c);
		// First clear what is there, so a smaller set never leaves old pieces behind.
		store.deleteBytes(new DeleteBytesRequest.Builder().setDeleteAll(true).build()).continueWithTask(x -> {
			List<Task<Integer>> all = new ArrayList<>();
			for (Map.Entry<String, byte[]> p : pieces.entrySet()) {
				all.add(store.storeBytes(new StoreBytesData.Builder().setKey(p.getKey()).setBytes(p.getValue()).build()));
			}
			return Tasks.whenAll(all);
		}).addOnCompleteListener(t -> {
			if (!t.isSuccessful()) Log.w(TAG, "save", t.getException());
			done.on(t.isSuccessful());
		});
	}

	static void load(Context c, Loaded done) {
		Blockstore.getClient(c).retrieveBytes(new RetrieveBytesRequest.Builder().setRetrieveAll(true).build())
				.addOnCompleteListener(t -> {
					Map<String, byte[]> out = new HashMap<>();
					if (t.isSuccessful()) {
						for (Map.Entry<String, RetrieveBytesResponse.BlockstoreData> e : t.getResult().getBlockstoreDataMap().entrySet()) {
							out.put(e.getKey(), e.getValue().getBytes());
						}
					} else {
						Log.w(TAG, "load", t.getException());
					}
					done.on(out);
				});
	}
}
