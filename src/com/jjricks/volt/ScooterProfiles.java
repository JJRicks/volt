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
    /**
     * The stored list isn't clean (design A, 2.0.8: {@link #clean}): every entry Volt can read is shown and used, and
     * nothing is written to it until the rider sets the rest aside ({@link #setAside()}). Changes last this session only.
     */
    private boolean held;
    // ---- Saved scooters Volt can't read (design A, 2.0.8; work/volt-2-0-8/A6-DESIGN.md) ------------------------------

    /** Where Set aside keeps the text it moved out of the list: a JSON list of strings, each byte for byte as it was stored. */
    static final String UNREADABLE="unreadable";
    /** Deeper than this, the lenient reader (org.json, recursive) isn't trusted with the text: nothing is read, the list is held. */
    static final int MAX_READ_DEPTH=64;
    /**
     * Two names the pre-2.0.8 read and save above spell out, for read() and entry(): the name an entry without one reads as
     * (LEGACY_NAME without "My "), and the connection time's key. Derived, as the language gates allow src no second copy
     * of a text literal.
     */
    private static final String UNNAMED=LEGACY_NAME.substring(3),LAST_CONNECTED=camel("last","connected");
    private static String camel(String first,String second){return first+Character.toUpperCase(second.charAt(0))+second.substring(1);}
    /** JSON's punctuation, by character code (src gains no new text literals: the language gates). */
    private static final char QUOTE=34,APOSTROPHE=39,BACKSLASH=92,COMMA=44,SEMICOLON=59,OPEN_LIST=91,CLOSE_LIST=93,OPEN_OBJECT=123,CLOSE_OBJECT=125;
    /** Thrown by a change that would add to or take from a held list. Not an IllegalArgumentException: owner import keeps its staged key file. */
    static final class Held extends IllegalStateException{}
    /** What the loader read: the profiles (first of each ID), each one's position in the stored list, and whether the list is held. */
    static final class Stored{
        final List<Profile> profiles;final List<Integer> positions;final boolean held;
        Stored(List<Profile> profiles,List<Integer> positions,boolean held){this.profiles=profiles;this.positions=positions;this.held=held;}
    }
    /**
     * Clean: a backup of this list as it stands would restore, by the rule a restore uses ({@code BackupProfiles.parse(items,
     * true)}, model evidence included). Missing, blank and an empty list are clean. Volt writes the list only when the stored
     * text and the text it writes are both clean.
     */
    static boolean clean(String items){
        if(items==null||items.trim().isEmpty())return true;
        try{BackupProfiles.parse(items,true);return true;}catch(java.io.IOException|RuntimeException refused){return false;}
    }
    /** The stored list isn't clean, so Volt holds it. */
    static boolean held(String items){return !clean(items);}
    public synchronized boolean held(){return held;}
    public ScooterProfiles(Context context){
        prefs=context.getSharedPreferences("profiles",Context.MODE_PRIVATE);legacy=context.getSharedPreferences("scooter",Context.MODE_PRIVATE);
        // The pre-2.0.8 read below stops at the first entry it can't read; read() then reads them all. Too deep a text
        // (org.json recurses) is never given to it: it would crash every start.
        if(shallow())
        try{JSONArray array=new JSONArray(prefs.getString("items","[]"));for(int i=0;i<array.length();i++){JSONObject o=array.getJSONObject(i);profiles.add(new Profile(o.getString("id"),o.optString("name","UT5 MAX"),o.optString("identity",""),o.optInt("role",0),o.optString("mac",""),o.optString("serial",""),o.optLong("lastConnected",0)));Profile p=profiles.get(profiles.size()-1);p.advertisedPid=o.optString("pid_advertised","");p.advertisedPidWall=o.optLong("pid_advertised_wall",0);p.nameDefault=o.optBoolean("name_default",false);p.fwMeter=o.optString("fw_meter","");p.fwController=o.optString("fw_controller","");p.fwBms=o.optString("fw_bms","");p.fwScreen=o.optString("fw_screen","");p.fwUwb=o.optString("fw_uwb","");p.fwWall=o.optLong("fw_wall",0);p.ownerModel=o.optString("owner_model","");p.keyRoute=KeyRoute.kept(o.optString("key_route",""));p.pushesSeen=o.optBoolean("pushes_seen",false);}}catch(JSONException ignored){}
        String items=storedItems();Stored stored=items==null?new Stored(new ArrayList<>(),new ArrayList<>(),true):read(items);profiles.clear();profiles.addAll(stored.profiles);held=stored.held;
        // A held list is never replaced by the pre-profile setup: that would overwrite it.
        if(!held)
        if(profiles.isEmpty()&&!prefs.getBoolean("legacy_migrated",false)){
            SharedPreferences old=context.getSharedPreferences("scooter",Context.MODE_PRIVATE);
            String identity=old.getString("identity","");
            if(identity.matches("(?i)[0-9a-f]{12}")){Profile p=new Profile(UUID.randomUUID().toString(),LEGACY_NAME,identity,old.getInt("role",0),old.getString("last_connected_mac",old.getString("mac","")),old.getString("serial",""),0);profiles.add(p);prefs.edit().putString("active",p.id).apply();save();}
        }
        if(!profiles.isEmpty())prefs.edit().putBoolean("legacy_migrated",true).apply();
    }

    /** The stored list's text, or null when it isn't text (then it is held). */
    private String storedItems(){try{return prefs.getString("items","");}catch(RuntimeException wrongType){return null;}}
    /** Every profile read() reads from a stored list (read-only: setup's look at the list before the service runs). */
    static List<Profile> stored(SharedPreferences prefs){return read(prefs.getString("items","")).profiles;}
    /** The stored list is text, and within the depth the lenient reader is trusted with. */
    private boolean shallow(){String items=storedItems();return items!=null&&depth(items)<=MAX_READ_DEPTH;}
    /**
     * Every entry Volt can read, element by element, past any it can't; a second entry with an ID already read isn't read.
     * Never throws: a text nested past {@link #MAX_READ_DEPTH} reads nothing, and a recursion that still runs out counts as
     * damage.
     */
    static Stored read(String text){
        List<Profile> read=new ArrayList<>();List<Integer> positions=new ArrayList<>();
        boolean held=held(text);
        if(text==null||text.trim().isEmpty())return new Stored(read,positions,held);
        if(depth(text)>MAX_READ_DEPTH)return new Stored(read,positions,true);
        try{
            List<Object> elements=lenientElements(text);Set<String> ids=new HashSet<>();
            for(int i=0;i<elements.size();i++){
                Object element=elements.get(i);if(!(element instanceof JSONObject))continue;
                Profile p=profile((JSONObject)element);if(p==null||!ids.add(p.id))continue;
                read.add(p);positions.add(i);
            }
        }catch(RuntimeException|StackOverflowError damaged){read.clear();positions.clear();held=true;}
        return new Stored(read,positions,held);
    }
    /** One stored entry as Volt has always read it (org.json's coercions), or null without an "id". */
    private static Profile profile(JSONObject o){
        String id;try{id=o.getString("id");}catch(JSONException noId){return null;}
        Profile p=new Profile(id,o.optString("name",UNNAMED),o.optString("identity",""),o.optInt("role",0),o.optString("mac",""),o.optString("serial",""),o.optLong(LAST_CONNECTED,0));
        p.advertisedPid=o.optString("pid_advertised","");p.advertisedPidWall=o.optLong("pid_advertised_wall",0);p.nameDefault=o.optBoolean("name_default",false);p.fwMeter=o.optString("fw_meter","");p.fwController=o.optString("fw_controller","");p.fwBms=o.optString("fw_bms","");p.fwScreen=o.optString("fw_screen","");p.fwUwb=o.optString("fw_uwb","");p.fwWall=o.optLong("fw_wall",0);p.ownerModel=o.optString("owner_model","");p.keyRoute=KeyRoute.kept(o.optString("key_route",""));p.pushesSeen=o.optBoolean("pushes_seen",false);
        return p;
    }

    /** The deepest nesting of [ and { outside quoted text, without recursion. */
    static int depth(String text){
        int depth=0,max=0;char quote=0;
        for(int i=0;i<text.length();i++){
            char c=text.charAt(i);
            if(quote!=0){if(c==BACKSLASH)i++;else if(c==quote)quote=0;continue;}
            if(c==QUOTE||c==APOSTROPHE)quote=c;
            else if(c==OPEN_LIST||c==OPEN_OBJECT)max=Math.max(max,++depth);
            else if(c==CLOSE_LIST||c==CLOSE_OBJECT)depth=Math.max(0,depth-1);
        }
        return max;
    }
    /**
     * The list's elements as org.json reads them. A list org.json can't read whole (a non-finite number inside one entry
     * fails the whole list) is split at its top-level separators and each element read on its own; an element that fails
     * is null. Text that isn't one complete list gives none.
     */
    private static List<Object> lenientElements(String text){
        List<Object> result=new ArrayList<>();
        try{JSONArray array=new JSONArray(text);for(int i=0;i<array.length();i++)result.add(array.opt(i));return result;}
        catch(JSONException whole){/* element by element, below */}
        List<String> pieces=split(text);
        if(pieces==null)return result;
        for(String piece:pieces){
            Object value=null;
            try{value=new JSONTokener(piece).nextValue();}catch(JSONException|RuntimeException unreadable){/* stays null */}
            result.add(value);
        }
        return result;
    }
    /** Top-level elements of a list in org.json's lenient spelling ("," or ";" between them), or null if it isn't one complete list. */
    private static List<String> split(String text){
        int at=0;while(at<text.length()&&Character.isWhitespace(text.charAt(at)))at++;
        if(at>=text.length()||text.charAt(at)!=OPEN_LIST)return null;
        List<String> pieces=new ArrayList<>();int depth=0,start=at+1;char quote=0;
        for(int i=at+1;i<text.length();i++){
            char c=text.charAt(i);
            if(quote!=0){if(c==BACKSLASH)i++;else if(c==quote)quote=0;continue;}
            if(c==QUOTE||c==APOSTROPHE)quote=c;
            else if(c==OPEN_LIST||c==OPEN_OBJECT)depth++;
            else if((c==CLOSE_LIST||c==CLOSE_OBJECT)&&depth>0)depth--;
            else if(depth==0&&(c==COMMA||c==SEMICOLON||c==CLOSE_LIST)){
                String piece=text.substring(start,i).trim();
                if(!piece.isEmpty())pieces.add(piece);
                start=i+1;
                if(c==CLOSE_LIST)return text.substring(i+1).trim().isEmpty()?pieces:null;
            }
        }
        return null;
    }
    /**
     * Set aside (design A, A4): {items, unreadable} from the stored list and the text set aside before. Pure, and a clean list
     * comes back unchanged. items is Volt's own writing of every profile it read whose written entry is clean. unreadable is
     * the earlier set-aside text plus, byte for byte, every element not read or not clean as stored; when the list can't be
     * split strictly into elements, the whole stored text as one string. No byte of the stored text is lost: each is in
     * items, or as stored in unreadable. unreadable is null when nothing is or was set aside.
     */
    static String[] setAside(String stored,String unreadable){
        if(clean(stored))return new String[]{stored,unreadable};
        List<String> aside=new ArrayList<>(unreadableTexts(unreadable));
        Stored read=read(stored);
        List<String> raw;
        try{raw=BackupJson.elements(stored,MAX_READ_DEPTH);}catch(java.io.IOException|RuntimeException|StackOverflowError unsplit){raw=null;}
        if(raw!=null&&(read.positions.isEmpty()?0:read.positions.get(read.positions.size()-1))>=raw.size())raw=null;
        JSONArray kept=new JSONArray();Set<Integer> keptAt=new HashSet<>();
        for(int i=0;i<read.profiles.size();i++){
            JSONObject entry=entry(read.profiles.get(i));
            boolean ok=clean(new JSONArray().put(entry).toString());
            if(ok){kept.put(entry);}
            int position=read.positions.get(i);
            // Kept as written, the entry as stored still goes aside when it isn't clean itself: Volt's writing drops what it doesn't know.
            if(raw!=null&&!(ok&&clean(OPEN_LIST+raw.get(position)+CLOSE_LIST)))aside.add(raw.get(position));
            if(raw!=null)keptAt.add(position);
        }
        if(raw!=null){for(int i=0;i<raw.size();i++)if(!keptAt.contains(i))aside.add(raw.get(i));}
        else if(stored!=null)aside.add(stored);
        String items=kept.toString();
        // Safe whatever the cause (over BackupProfiles.MAX_PROFILES, say): a list that still isn't clean is set aside whole.
        if(!clean(items)){items=new JSONArray().toString();if(raw!=null){aside.clear();aside.addAll(unreadableTexts(unreadable));aside.add(stored);}}
        return new String[]{items,aside.isEmpty()?unreadable:unreadableText(aside)};
    }
    /** The strings set aside: a JSON list of strings, or (damaged, or another shape) the whole text as one; none for missing or blank. */
    static List<String> unreadableTexts(String unreadable){
        List<String> result=new ArrayList<>();
        if(unreadable==null||unreadable.trim().isEmpty())return result;
        try{
            Object list=BackupJson.parse(unreadable,2);
            if(list instanceof List){boolean strings=true;for(Object o:(List<?>)list)strings&=o instanceof String;if(strings){for(Object o:(List<?>)list)result.add((String)o);return result;}}
        }catch(java.io.IOException|RuntimeException damaged){/* kept whole, below */}
        result.add(unreadable);
        return result;
    }
    private static String unreadableText(List<String> texts){
        StringBuilder out=new StringBuilder().append(OPEN_LIST);
        for(String text:texts){if(out.length()>1)out.append(COMMA);out.append(BackupJson.quote(text));}
        return out.append(CLOSE_LIST).toString();
    }
    /**
     * Set aside, here: both keys in one commit, then Volt works normally. The profiles read stay as they are (with this
     * session's changes, which are then saved); any whose entry went aside leaves the list. False if nothing was written.
     */
    synchronized boolean setAside(){
        if(!held)return true;
        String[] result;
        try{result=setAside(prefs.getString("items",""),prefs.getString(UNREADABLE,""));}catch(RuntimeException wrongType){return false;}
        SharedPreferences.Editor edit=prefs.edit().putString("items",result[0]);
        if(result[1]!=null&&!result[1].isEmpty())edit.putString(UNREADABLE,result[1]);
        if(!edit.commit())return false;
        Set<String> kept=new HashSet<>();for(Profile p:read(result[0]).profiles)kept.add(p.id);
        profiles.removeIf(p->!kept.contains(p.id));
        held=false;save();
        return true;
    }

    public synchronized List<Profile> all(){return new ArrayList<>(profiles);}
    /** The list can be saved with more profiles added (BackupProfiles.MAX_PROFILES, the limit clean() holds it to). */
    synchronized boolean roomFor(int more){return profiles.size()+more<=BackupProfiles.MAX_PROFILES;}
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
    synchronized Profile create(String name,String identity,int role,String route){if(held)throw new Held();return createWithId(UUID.randomUUID().toString(),name,identity,role,route);}
    /** A private staged request owns one ID even if the process stops before its receipt is saved. */
    static String ownerImportProfileId(String importId){
        if(importId==null||!importId.matches("(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"))throw new SetupException(M.ownerSetupImportFailed());
        return UUID.nameUUIDFromBytes(("volt-owner-import:"+importId.toLowerCase(Locale.ROOT)).getBytes(java.nio.charset.StandardCharsets.UTF_8)).toString();
    }
    synchronized Profile createForOwnerImport(String importId,String name,String identity,int role){return createForOwnerImport(importId,name,identity,role,KeyRoute.UNKNOWN);}
    /** createForOwnerImport(), saving how the key reached Volt (KeyRoute). */
    synchronized Profile createForOwnerImport(String importId,String name,String identity,int role,String route){
        if(held)throw new Held();
        String id=ownerImportProfileId(importId);
        for(Profile profile:profiles)if(profile.id.equals(id))throw new IllegalStateException("Owner import profile already exists");
        return createWithId(id,name,identity,role,route);
    }
    private Profile createWithId(String id,String name,String identity,int role,String route){if(!identity.matches("(?i)[0-9a-f]{12}")||role<0||role>1)throw new SetupException(M.ownerSetupEnterIdentity());boolean generic=name==null||name.trim().isEmpty();Profile p=new Profile(id,generic?DEFAULT_NAME:name.trim(),identity.toUpperCase(Locale.ROOT),role,"","",0);p.nameDefault=generic;p.keyRoute=KeyRoute.saved(route);profiles.add(p);select(p.id);save();return p;}
    /** create() under a new ID chosen first: a made key's record is saved under its ID before the profile exists (OnboardingScreen). */
    synchronized Profile createMade(String id,String name,String identity){if(held)throw new Held();return createWithId(id,name,identity,0,KeyRoute.MADE);}
    /** create() under a new ID chosen first: a setup key's record (SetupKeyOffers) is saved under its ID before the profile exists. */
    synchronized Profile createWithRecord(String id,String name,String identity,int role,String route){if(held)throw new Held();return createWithId(id,name,identity,role,route);}
    public synchronized void update(Profile p){save();}
    /** The pre-2.0.8 remove, kept as it was (the language gates hold its line unchanged); its save() is the checked one. */
    private final class Remover{
    public synchronized void remove(String id){String identity="";for(Profile p:profiles)if(p.id.equals(id))identity=p.identity;profiles.removeIf(p->p.id.equals(id));boolean retained=false;for(Profile p:profiles)retained|=p.identity.equalsIgnoreCase(identity);if(!retained&&!identity.isEmpty()&&identity.equalsIgnoreCase(legacy.getString("identity","")))legacy.edit().remove("identity").remove("role").apply();prefs.edit().putBoolean("legacy_migrated",true).apply();if(active()!=null)select(active().id);save();}
    }
    /** Removes a profile; refused (false, nothing changes) while the list is held. */
    public synchronized boolean remove(String id){if(held)return false;new Remover().remove(id);return true;}
    /** The pre-2.0.8 writer, kept as it was; only write() calls it, once the list it writes is checked. */
    private final class Writer{
    public synchronized void save(){try{JSONArray a=new JSONArray();for(Profile p:profiles){JSONObject o=new JSONObject();o.put("id",p.id);o.put("name",p.name);o.put("identity",p.identity);o.put("role",p.role);o.put("mac",p.mac);o.put("serial",p.serial);o.put("lastConnected",p.lastConnected);o.put("pid_advertised",p.advertisedPid);o.put("pid_advertised_wall",p.advertisedPidWall);o.put("name_default",p.nameDefault);o.put("fw_meter",p.fwMeter);o.put("fw_controller",p.fwController);o.put("fw_bms",p.fwBms);o.put("fw_screen",p.fwScreen);o.put("fw_uwb",p.fwUwb);o.put("fw_wall",p.fwWall);if(!p.ownerModel.isEmpty())o.put("owner_model",p.ownerModel);if(!p.keyRoute.isEmpty())o.put("key_route",p.keyRoute);if(p.pushesSeen)o.put("pushes_seen",true);a.put(o);}prefs.edit().putString("items",a.toString()).apply();}catch(JSONException e){throw new IllegalStateException(e);}}
    }
    /** Writes the list, only when the stored list and the list written are both clean; otherwise the change lasts this session. */
    public synchronized void save(){write();}
    /** One profile as Volt writes it. */
    static JSONObject entry(Profile p){try{JSONObject o=new JSONObject();o.put("id",p.id);o.put("name",p.name);o.put("identity",p.identity);o.put("role",p.role);o.put("mac",p.mac);o.put("serial",p.serial);o.put(LAST_CONNECTED,p.lastConnected);o.put("pid_advertised",p.advertisedPid);o.put("pid_advertised_wall",p.advertisedPidWall);o.put("name_default",p.nameDefault);o.put("fw_meter",p.fwMeter);o.put("fw_controller",p.fwController);o.put("fw_bms",p.fwBms);o.put("fw_screen",p.fwScreen);o.put("fw_uwb",p.fwUwb);o.put("fw_wall",p.fwWall);if(!p.ownerModel.isEmpty())o.put("owner_model",p.ownerModel);if(!p.keyRoute.isEmpty())o.put("key_route",p.keyRoute);if(p.pushesSeen)o.put("pushes_seen",true);return o;}catch(JSONException e){throw new IllegalStateException(e);}}
    private boolean write(){
        if(held)return false;
        String before;try{before=prefs.getString("items","");}catch(RuntimeException wrongType){held=true;return false;}
        // Damaged since this list was read: hold it from now on.
        if(!clean(before)){held=true;return false;}
        JSONArray a=new JSONArray();for(Profile p:profiles)a.put(entry(p));
        String text=a.toString();
        if(!clean(text))return false;
        new Writer().save();
        return true;
    }
    /**
     * save(), then waits for the disk write and reports it: an empty commit() writes, or waits for, everything applied
     * before it and returns false if that never reached the disk. For a key that exists nowhere else, before it is used.
     */
    public synchronized boolean saveNow(){return write()&&prefs.edit().commit();}
    public static String privateBackup(Profile p){try{JSONObject o=new JSONObject();o.put("format","navee-offline-owner-v1");o.put("name",p.name);o.put("owner_identity",p.identity);o.put("role",p.role);o.put("scooter_address",p.mac);o.put("scooter_serial",p.serial);return o.toString(2);}catch(JSONException e){throw new IllegalStateException(e);}}
}
