package com.jjricks.volt;

import android.content.Context;
import android.content.SharedPreferences;
import java.util.*;
import org.json.*;

/** Private local owner profiles. Credentials are never included in ordinary diagnostics exports. */
public final class ScooterProfiles {
    /** The name Volt itself once gave every migrated or Shizuku-captured profile, whatever its model. */
    static final String LEGACY_NAME="My UT5 MAX";
    /** A stored default name as shown: the stored English stays the id, anything else (a typed name) shows as it is. */
    static String nameText(String stored){
        if(DEFAULT_NAME.equals(stored))return T.ownerProfileDefaultName();
        if(M.mainNameImported().english().equals(stored))return T.mainNameImported();
        if(M.mainNameNavee().english().equals(stored))return T.mainNameNavee();
        return stored;
    }
    /** The name a profile gets when none was typed. Stored in English; {@link Profile#displayName()} shows it translated. */
    static final String DEFAULT_NAME="Scooter";
    public static final class Profile {
        public String id,name,identity,mac,serial; public int role; public long lastConnected;
        /** Advertised model ID, written only after an authenticated serial match on that MAC. "" = not captured. */
        public String advertisedPid=""; public long advertisedPidWall;
        /** True while the name is Volt's generic default; a user rename clears it. */
        public boolean nameDefault;
        /** Last-seen 0x73 firmware: display and reports only, never authorisation for a gated control. */
        public String fwMeter="",fwController="",fwBms="",fwScreen="",fwUwb=""; public long fwWall;
        /** The listed NAVEE model the owner said this scooter is ("" = not answered): Volt's name and photo for it until Volt can identify it. */
        public String ownerModel="";
        /**
         * This scooter has pushed live frames (0x90, 0x91 or 0x92) on some connection: only such a scooter (or any UT5 MAX)
         * is ever judged switched off while answering (ScooterPowerState.armed). Learned, never cleared.
         */
        public boolean pushesSeen;
        /** How the owner key reached Volt (KeyRoute's words; "" = not saved: unknown). Saved with the key, never the key itself. */
        public String keyRoute="";
        public Profile(String id,String name,String identity,int role,String mac,String serial,long lastConnected){this.id=id;this.name=name;this.identity=identity;this.role=role;this.mac=mac;this.serial=serial;this.lastConnected=lastConnected;}
        public int pid(){try{return Integer.parseInt(serial.substring(1,5));}catch(Exception e){return -1;}}
        /** This connection's descriptor: session firmware (fresh = read in this session) plus the saved identity evidence. */
        public DeviceDescriptor descriptor(DeviceDescriptor.Firmware session,boolean fresh,DeviceDescriptor.Transport t){return DeviceDescriptor.of(serial,advertisedPid,advertisedPidWall,session,fresh,t,role).withOwnerModel(ownerModel);}
        /** Saved evidence only (no session firmware, standard transport), for model assumptions in dashboards and stats. */
        public DeviceDescriptor savedDescriptor(){return descriptor(DeviceDescriptor.Firmware.NONE,false,DeviceDescriptor.Transport.STANDARD);}
        /** The name to show: Volt's own default name in the current language while it is still that default, else the name as saved. */
        public String displayName(){return nameDefault&&DEFAULT_NAME.equals(name)?T.ownerProfileDefaultName():name;}
        /** As displayName(), and Volt's other default names (an imported scooter, an unnamed scan) are shown translated too. */
        public String shownName(){return nameDefault?nameText(name):name;}
        public boolean configured(){try{return (role==0||role==1)&&Protocol.fromHex(identity).length==6;}catch(Exception e){return false;}}
    }
    private final SharedPreferences prefs,legacy;
    private final ArrayList<Profile> profiles=new ArrayList<>();
    /** Saved entries this version can't read, as stored: never dropped, save() writes them back unchanged (read()). */
    private final ArrayList<String> unreadable=new ArrayList<>();
    /** The saved list as read(): the profiles Volt can read, in order, and the text of every entry it can't. */
    static final class Stored{final List<Profile> profiles=new ArrayList<>();final List<String> unreadable=new ArrayList<>();}
    /**
     * The saved list, read entry by entry. An entry Volt can't read (not an object, no "id", or a value Android's reader
     * refuses) is kept as its stored text, never dropped: save() writes it back after the profiles, so one damaged entry
     * can't take an owner key saved after it (before 2.0.8 the first such entry ended the read, and the next save deleted
     * it and every scooter after it). The backup's reader (BackupJson) splits the list so each entry keeps its exact text;
     * a list only Android's reader can split keeps its own spelling of each entry; a list neither can split is kept whole,
     * as one text entry, so no save writes over it; so is a list with an entry that has no text form (a non-finite number
     * Android's lenient reader let in, which its writer refuses). Never throws: Volt reads this list at every start.
     */
    static Stored read(String items){
        Stored result=new Stored();
        if(items==null||items.trim().isEmpty())return result;
        List<String> elements=null;
        try{elements=BackupJson.elements(items,BackupProfiles.SPLIT_DEPTH);}catch(java.io.IOException|RuntimeException notSplit){/* Android's reader below */}
        if(elements!=null){for(String element:elements){Profile p;try{p=profile(new JSONObject(element));}catch(JSONException|RuntimeException bad){p=null;}keep(result,p,element);}return result;}
        JSONArray array;
        try{array=new JSONArray(items);}catch(JSONException|RuntimeException whole){return whole(items);}
        for(int i=0;i<array.length();i++){Object value=array.opt(i);Profile p;try{p=value instanceof JSONObject?profile((JSONObject)value):null;}catch(JSONException|RuntimeException bad){p=null;}
            String text=p==null?text(value):null;if(p==null&&text==null)return whole(items);keep(result,p,text);}
        return result;
    }
    /** The whole stored list kept as one text entry, nothing read. */
    private static Stored whole(String items){Stored result=new Stored();result.unreadable.add(JSONObject.quote(items));return result;}
    private static void keep(Stored into,Profile p,String text){if(p!=null)into.profiles.add(p);else into.unreadable.add(text);}
    /** One element as Android's writer spells it, or null if it has no text form (a non-finite number, inside it or alone). */
    private static String text(Object value){try{String list=new JSONArray().put(value).toString();return list==null||list.length()<2?null:list.substring(1,list.length()-1);}catch(RuntimeException none){return null;}}
    private static Profile profile(JSONObject o)throws JSONException{Profile p=new Profile(o.getString("id"),o.optString("name","UT5 MAX"),o.optString("identity",""),o.optInt("role",0),o.optString("mac",""),o.optString("serial",""),o.optLong("lastConnected",0));p.advertisedPid=o.optString("pid_advertised","");p.advertisedPidWall=o.optLong("pid_advertised_wall",0);p.nameDefault=o.optBoolean("name_default",false);p.fwMeter=o.optString("fw_meter","");p.fwController=o.optString("fw_controller","");p.fwBms=o.optString("fw_bms","");p.fwScreen=o.optString("fw_screen","");p.fwUwb=o.optString("fw_uwb","");p.fwWall=o.optLong("fw_wall",0);p.ownerModel=o.optString("owner_model","");p.keyRoute=KeyRoute.kept(o.optString("key_route",""));p.pushesSeen=o.optBoolean("pushes_seen",false);return p;}
    public ScooterProfiles(Context context){
        prefs=context.getSharedPreferences("profiles",Context.MODE_PRIVATE);legacy=context.getSharedPreferences("scooter",Context.MODE_PRIVATE);
        Stored stored=read(prefs.getString("items","[]"));profiles.addAll(stored.profiles);unreadable.addAll(stored.unreadable);
        if(profiles.isEmpty()&&!prefs.getBoolean("legacy_migrated",false)){
            SharedPreferences old=context.getSharedPreferences("scooter",Context.MODE_PRIVATE);
            String identity=old.getString("identity","");
            if(identity.matches("(?i)[0-9a-f]{12}")){Profile p=new Profile(UUID.randomUUID().toString(),LEGACY_NAME,identity,old.getInt("role",0),old.getString("last_connected_mac",old.getString("mac","")),old.getString("serial",""),0);profiles.add(p);prefs.edit().putString("active",p.id).apply();save();}
        }
        if(!profiles.isEmpty())prefs.edit().putBoolean("legacy_migrated",true).apply();
    }
    public synchronized List<Profile> all(){return new ArrayList<>(profiles);}
    /** Hardware belongs to one profile; the same owner identity may belong to several scooters. */
    public synchronized Profile hardwareMatch(String excludedProfileId,String mac,String serial){
        for(Profile p:profiles){
            if(p.id.equals(excludedProfileId))continue;
            if(mac!=null&&!mac.isEmpty()&&mac.equalsIgnoreCase(p.mac)
                    ||serial!=null&&!serial.isEmpty()&&serial.equalsIgnoreCase(p.serial))return p;
        }
        return null;
    }
    public synchronized Profile active(){String id=prefs.getString("active","");for(Profile p:profiles)if(p.id.equals(id))return p;return profiles.isEmpty()?null:profiles.get(0);}
    public synchronized void select(String id){prefs.edit().putString("active",id).apply();}
    public synchronized Profile create(String name,String identity,int role){return create(name,identity,role,KeyRoute.UNKNOWN);}
    /** create(), saving how the key reached Volt (KeyRoute). */
    synchronized Profile create(String name,String identity,int role,String route){return createWithId(UUID.randomUUID().toString(),name,identity,role,route);}
    /** A private staged request owns one ID even if the process stops before its receipt is saved. */
    static String ownerImportProfileId(String importId){
        if(importId==null||!importId.matches("(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"))throw new SetupException(M.ownerSetupImportFailed());
        return UUID.nameUUIDFromBytes(("volt-owner-import:"+importId.toLowerCase(Locale.ROOT)).getBytes(java.nio.charset.StandardCharsets.UTF_8)).toString();
    }
    synchronized Profile createForOwnerImport(String importId,String name,String identity,int role){return createForOwnerImport(importId,name,identity,role,KeyRoute.UNKNOWN);}
    /** createForOwnerImport(), saving how the key reached Volt (KeyRoute). */
    synchronized Profile createForOwnerImport(String importId,String name,String identity,int role,String route){
        String id=ownerImportProfileId(importId);
        for(Profile profile:profiles)if(profile.id.equals(id))throw new IllegalStateException("Owner import profile already exists");
        return createWithId(id,name,identity,role,route);
    }
    private Profile createWithId(String id,String name,String identity,int role,String route){if(!identity.matches("(?i)[0-9a-f]{12}")||role<0||role>1)throw new SetupException(M.ownerSetupEnterIdentity());boolean generic=name==null||name.trim().isEmpty();Profile p=new Profile(id,generic?DEFAULT_NAME:name.trim(),identity.toUpperCase(Locale.ROOT),role,"","",0);p.nameDefault=generic;p.keyRoute=KeyRoute.saved(route);profiles.add(p);select(p.id);save();return p;}
    /** create() under a new ID chosen first: a made key's record is saved under its ID before the profile exists (OnboardingScreen). */
    synchronized Profile createMade(String id,String name,String identity){return createWithId(id,name,identity,0,KeyRoute.MADE);}
    /** create() under a new ID chosen first: a setup key's record (SetupKeyOffers) is saved under its ID before the profile exists. */
    synchronized Profile createWithRecord(String id,String name,String identity,int role,String route){return createWithId(id,name,identity,role,route);}
    public synchronized void update(Profile p){save();}
    public synchronized void remove(String id){String identity="";for(Profile p:profiles)if(p.id.equals(id))identity=p.identity;profiles.removeIf(p->p.id.equals(id));boolean retained=false;for(Profile p:profiles)retained|=p.identity.equalsIgnoreCase(identity);if(!retained&&!identity.isEmpty()&&identity.equalsIgnoreCase(legacy.getString("identity","")))legacy.edit().remove("identity").remove("role").apply();prefs.edit().putBoolean("legacy_migrated",true).apply();if(active()!=null)select(active().id);save();}
    public synchronized void save(){try{JSONArray a=new JSONArray();for(Profile p:profiles){JSONObject o=new JSONObject();o.put("id",p.id);o.put("name",p.name);o.put("identity",p.identity);o.put("role",p.role);o.put("mac",p.mac);o.put("serial",p.serial);o.put("lastConnected",p.lastConnected);o.put("pid_advertised",p.advertisedPid);o.put("pid_advertised_wall",p.advertisedPidWall);o.put("name_default",p.nameDefault);o.put("fw_meter",p.fwMeter);o.put("fw_controller",p.fwController);o.put("fw_bms",p.fwBms);o.put("fw_screen",p.fwScreen);o.put("fw_uwb",p.fwUwb);o.put("fw_wall",p.fwWall);if(!p.ownerModel.isEmpty())o.put("owner_model",p.ownerModel);if(!p.keyRoute.isEmpty())o.put("key_route",p.keyRoute);if(p.pushesSeen)o.put("pushes_seen",true);a.put(o);}prefs.edit().putString("items",withUnreadable(a.toString())).apply();}catch(JSONException e){throw new IllegalStateException(e);}}
    /** The list with every entry read() couldn't read written back after the profiles, as it was stored. */
    private String withUnreadable(String list){if(unreadable.isEmpty())return list;StringBuilder out=new StringBuilder(list.substring(0,list.length()-1));for(String raw:unreadable)out.append(out.length()>1?",":"").append(raw);return out.append(']').toString();}
    /**
     * save(), then waits for the disk write and reports it: an empty commit() writes, or waits for, everything applied
     * before it and returns false if that never reached the disk. For a key that exists nowhere else, before it is used.
     */
    public synchronized boolean saveNow(){save();return prefs.edit().commit();}
    public static String privateBackup(Profile p){try{JSONObject o=new JSONObject();o.put("format","navee-offline-owner-v1");o.put("name",p.name);o.put("owner_identity",p.identity);o.put("role",p.role);o.put("scooter_address",p.mac);o.put("scooter_serial",p.serial);return o.toString(2);}catch(JSONException e){throw new IllegalStateException(e);}}
}
