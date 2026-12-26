package com.pkmnapps.nearby_connections;

import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.X509EncodedKeySpec;
import java.util.ArrayList;
import java.util.List;

import javax.crypto.Cipher;
import javax.crypto.KeyAgreement;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * Turns messages into packets that fit the air, and keeps them private: both
 * sides swap fresh keys first, everything after that is AES-GCM.
 */
class LongPipe {
	private static final int LIMIT = 256 * 1024;
	private final boolean client;
	private final KeyPair mine;
	private final ByteArrayOutputStream part = new ByteArrayOutputStream();
	private SecretKeySpec tx, rx;
	private long sent, got;

	LongPipe(boolean client) throws GeneralSecurityException {
		this.client = client;
		KeyPairGenerator g = KeyPairGenerator.getInstance("EC");
		g.initialize(new ECGenParameterSpec("secp256r1"));
		mine = g.generateKeyPair();
	}

	boolean isOpen() {
		return tx != null;
	}

	byte[] hello() {
		return mine.getPublic().getEncoded();
	}

	byte[] seal(byte[] message) throws GeneralSecurityException {
		return crypt(Cipher.ENCRYPT_MODE, tx, sent++, message);
	}

	static List<byte[]> split(byte[] message, int room) {
		List<byte[]> out = new ArrayList<>();
		int at = 0;
		do {
			int n = Math.min(room - 1, message.length - at);
			byte[] p = new byte[n + 1];
			p[0] = (byte) (at + n == message.length ? 1 : 0);
			System.arraycopy(message, at, p, 1, n);
			out.add(p);
			at += n;
		} while (at < message.length);
		return out;
	}

	/** Null while more packets are needed. The first message opens the pipe and comes back empty. */
	byte[] receive(byte[] packet) throws GeneralSecurityException {
		if (packet.length == 0 || part.size() + packet.length > LIMIT) throw new GeneralSecurityException("bad packet");
		part.write(packet, 1, packet.length - 1);
		if (packet[0] == 0) return null;
		byte[] whole = part.toByteArray();
		part.reset();
		if (rx != null) return crypt(Cipher.DECRYPT_MODE, rx, got++, whole);
		open(whole);
		return new byte[0];
	}

	private void open(byte[] theirs) throws GeneralSecurityException {
		KeyAgreement a = KeyAgreement.getInstance("ECDH");
		a.init(mine.getPrivate());
		a.doPhase(KeyFactory.getInstance("EC").generatePublic(new X509EncodedKeySpec(theirs)), true);
		byte[] secret = a.generateSecret();
		SecretKeySpec fromClient = key(secret, theirs, 1), fromServer = key(secret, theirs, 2);
		rx = client ? fromServer : fromClient;
		tx = client ? fromClient : fromServer;
	}

	private SecretKeySpec key(byte[] secret, byte[] theirs, int use) throws GeneralSecurityException {
		MessageDigest d = MessageDigest.getInstance("SHA-256");
		d.update(secret);
		d.update(client ? hello() : theirs);
		d.update(client ? theirs : hello());
		d.update((byte) use);
		return new SecretKeySpec(d.digest(), "AES");
	}

	private static byte[] crypt(int mode, SecretKeySpec key, long count, byte[] data) throws GeneralSecurityException {
		Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
		c.init(mode, key, new GCMParameterSpec(128, ByteBuffer.allocate(12).putLong(4, count).array()));
		return c.doFinal(data);
	}
}
