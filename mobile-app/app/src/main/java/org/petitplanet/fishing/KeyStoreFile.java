package org.petitplanet.fishing;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.UUID;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** One encrypted document. No keys, labels, URLs or account IDs in plaintext preferences. */
final class KeyStoreFile {
    private static final String ALIAS = "PetitFishing-v1";
    private static final String PROVIDER = "AndroidKeyStore";
    private static final int FLAGS = Base64.NO_WRAP;

    static final class Space {
        final String id, site, token, keyId, label, alias;
        Space(String id, String site, String token, String keyId, String label, String alias) {
            this.id = id;
            this.site = site;
            this.token = token;
            this.keyId = keyId;
            this.label = label;
            this.alias = alias;
        }
        Space(JSONObject input) throws Exception {
            this(input.getString("id"), input.getString("site"), input.getString("token"),
                    input.getString("keyId"), input.getString("label"), input.optString("alias"));
        }
        JSONObject json() throws Exception {
            return new JSONObject().put("id", id).put("site", site).put("token", token)
                    .put("keyId", keyId).put("label", label).put("alias", alias);
        }
        String title() { return alias.isEmpty() ? label : alias; }
    }

    private static KeyStoreFile instance;
    private final SharedPreferences prefs;
    private final ArrayList<Space> entries = new ArrayList<>();
    private String active = "";

    static synchronized KeyStoreFile get(Context context) throws Exception {
        if (instance == null) instance = new KeyStoreFile(context.getApplicationContext());
        return instance;
    }

    private static SecretKey key(boolean create) throws Exception {
        KeyStore ks = KeyStore.getInstance(PROVIDER);
        ks.load(null);
        if (ks.containsAlias(ALIAS)) return (SecretKey) ks.getKey(ALIAS, null);
        if (!create) throw new IllegalStateException("无法解密，请重新配置本机秘钥。");
        KeyGenerator gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER);
        gen.init(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setKeySize(256)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
        return gen.generateKey();
    }

    private KeyStoreFile(Context context) throws Exception {
        prefs = context.getSharedPreferences("secured_spaces", Context.MODE_PRIVATE);
        String saved = prefs.getString("payload", null);
        if (saved == null) return;
        String[] pair = saved.split(":", 2);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key(false), new GCMParameterSpec(128, Base64.decode(pair[0], FLAGS)));
        JSONObject data = new JSONObject(new String(cipher.doFinal(Base64.decode(pair[1], FLAGS)), StandardCharsets.UTF_8));
        JSONArray rows = data.getJSONArray("spaces");
        for (int i = 0; i < rows.length(); i++) entries.add(new Space(rows.getJSONObject(i)));
        active = data.optString("active", "");
    }

    private void commit(List<Space> next, String selected) throws Exception {
        JSONArray list = new JSONArray();
        for (Space s : next) list.put(s.json());
        byte[] plain = new JSONObject().put("spaces", list).put("active", selected)
                .toString().getBytes(StandardCharsets.UTF_8);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key(true));
        String sealed = Base64.encodeToString(cipher.getIV(), FLAGS) + ":" +
                Base64.encodeToString(cipher.doFinal(plain), FLAGS);
        if (!prefs.edit().putString("payload", sealed).commit()) throw new IllegalStateException("保存失败");
        entries.clear();
        entries.addAll(next);
        active = selected;
    }

    synchronized List<Space> list() { return Collections.unmodifiableList(new ArrayList<>(entries)); }

    synchronized Space selected() {
        for (Space s : entries) if (s.id.equals(active)) return s;
        return entries.isEmpty() ? null : entries.get(0);
    }

    synchronized void save(Space old, String site, String secret, String keyId, String label, String alias) throws Exception {
        ArrayList<Space> next = new ArrayList<>(entries);
        if (old != null) next.remove(old);
        next.removeIf(s -> s.site.equals(site) && s.keyId.equals(keyId));
        Space updated = new Space(UUID.randomUUID().toString(), site, secret, keyId, label, alias);
        next.add(updated);
        commit(next, updated.id);
    }

    synchronized void rename(Space item, String alias) throws Exception {
        ArrayList<Space> next = new ArrayList<>(entries);
        int i = next.indexOf(item);
        if (i < 0) return;
        next.set(i, new Space(item.id, item.site, item.token, item.keyId, item.label, alias));
        commit(next, active);
    }

    synchronized void select(Space item) throws Exception {
        if (entries.contains(item) && !active.equals(item.id)) commit(new ArrayList<>(entries), item.id);
    }

    synchronized void cycle() throws Exception {
        if (!entries.isEmpty()) select(entries.get((entries.indexOf(selected()) + 1) % entries.size()));
    }

    synchronized void remove(Space item) throws Exception {
        ArrayList<Space> next = new ArrayList<>(entries);
        next.remove(item);
        commit(next, next.isEmpty() ? "" : active.equals(item.id) ? next.get(0).id : active);
    }
}
