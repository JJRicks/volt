package com.jjricks.volt;

import java.io.IOException;
import java.util.*;

/** Pure reading of `profiles.items` for backup planning. Known fields are type-checked; fields
 * added by newer versions are tolerated and kept, because items are spliced as exact source text. */
final class BackupProfiles {
    static final int MAX_PROFILES = 2000, MAX_DEPTH = 8;
    /** Nesting a saved list may have and still be split into entries (readable, backable, ScooterProfiles.read): one entry
     * nested past MAX_DEPTH is refused on its own, never hiding the others. */
    static final int SPLIT_DEPTH = 64;
    static final class Profile {
        final String id, name, identity, mac, serial, raw;
        final int role;
        Profile(String id, String name, String identity, int role, String mac, String serial, String raw) {
            this.id=id;this.name=name;this.identity=identity;this.role=role;this.mac=mac;this.serial=serial;this.raw=raw;
        }
        /** Same rule as ScooterProfiles.Profile.configured(). */
        boolean configured(){return (role==0||role==1)&&identity.matches("(?i)[0-9a-f]{12}");}
        /** A non-empty serial identifies the scooter; otherwise owner identity plus address. */
        boolean sameScooter(Profile other) {
            if(!serial.isEmpty()||!other.serial.isEmpty())return !serial.isEmpty()&&serial.equalsIgnoreCase(other.serial);
            return !identity.isEmpty()&&!mac.isEmpty()&&identity.equalsIgnoreCase(other.identity)&&mac.equalsIgnoreCase(other.mac);
        }
    }
    private BackupProfiles() { }

    static List<Profile> parse(Object items) throws IOException {return parse(items,false);}
    /** With modelEvidence, a backup's profiles must also pass the model evidence bounds
     * ({@link #validModelEvidence}); staged backups are read this way, local profiles are not. */
    static List<Profile> parse(Object items, boolean modelEvidence) throws IOException {
        if(items==null)return new ArrayList<>();
        if(!(items instanceof String))throw new BackupException(M.backupEngineBackupInvalidScooterProfiles());
        String text=(String)items;List<String> raw;List<Profile> result=new ArrayList<>();
        try{raw=BackupJson.elements(text,MAX_DEPTH);}catch(IOException bad){throw new BackupException(M.backupEngineBackupUnreadableScooterProfiles(),bad);}
        if(raw.size()>MAX_PROFILES)throw new BackupException(M.backupEngineBackupTooManyScooter());
        Set<String> ids=new HashSet<>();
        for(String element:raw) {
            Map<String,Object> p;
            try{p=BackupJson.object(BackupJson.parse(element,MAX_DEPTH));}catch(IOException bad){throw new BackupException(M.backupEngineBackupUnreadableScooterProfiles(),bad);}
            Object id=p.get("id");
            if(!(id instanceof String)||((String)id).isEmpty()||((String)id).length()>128||!ids.add((String)id))throw new BackupException(M.backupEngineBackupInvalidScooterProfileIdentifiers());
            for(String field:new String[]{"name","identity","mac","serial"})if(p.containsKey(field)&&!(p.get(field) instanceof String))throw new BackupException(M.backupEngineBackupInvalidScooterProfileFields());
            Object role=p.get("role");
            if(p.containsKey("role")&&(!(role instanceof Number)||(((Number)role).doubleValue()!=0&&((Number)role).doubleValue()!=1)))throw new BackupException(M.backupEngineBackupInvalidScooterOwner());
            if(p.containsKey("lastConnected")&&!(p.get("lastConnected") instanceof Number))throw new BackupException(M.backupEngineBackupInvalidScooterConnection());
            if(modelEvidence&&!validModelEvidence(p))throw new BackupException(M.backupEngineBackupInvalidScooterProfileFields());
            String identity=text(p,"identity");if(!identity.isEmpty()&&!identity.matches("(?i)[0-9a-f]{12}"))throw new BackupException(M.backupEngineBackupInvalidScooterSetup());
            result.add(new Profile((String)id,p.containsKey("name")?text(p,"name"):"UT5 MAX",identity,role==null?0:((Number)role).intValue(),text(p,"mac"),text(p,"serial"),element));
        }
        return result;
    }
    /** Model evidence fields (advertised PID, last-seen firmware, default name, the owner's model answer) and the key's route (KeyRoute), with the same
     * types and bounds as AppDataBackup.validDescriptorFields so pure restores check them too. */
    static boolean validModelEvidence(Map<String,Object> p) {
        Object pid=p.get("pid_advertised");if(p.containsKey("pid_advertised")&&!(pid instanceof String&&((String)pid).matches("[0-9]{0,5}")))return false;
        for(String field:new String[]{"fw_meter","fw_controller","fw_bms","fw_screen","fw_uwb"}){Object v=p.get(field);if(p.containsKey(field)&&!(v instanceof String&&((String)v).matches("[\\x20-\\x7e]{0,16}")))return false;}
        Object owner=p.get("owner_model");if(p.containsKey("owner_model")&&!(owner instanceof String&&((String)owner).matches("[\\x20-\\x7e]{0,40}")))return false;
        Object route=p.get("key_route");if(p.containsKey("key_route")&&!(route instanceof String&&((String)route).matches(KeyRoute.SHAPE)))return false;
        for(String field:new String[]{"pid_advertised_wall","fw_wall"})if(p.containsKey(field)&&!(p.get(field) instanceof Number))return false;
        if(p.containsKey("pushes_seen")&&!(p.get("pushes_seen") instanceof Boolean))return false;
        return !p.containsKey("name_default")||p.get("name_default") instanceof Boolean;
    }
    /** Local items followed by the additions, each element's text unchanged. */
    static String join(List<Profile> local, List<Profile> added) {
        StringBuilder out=new StringBuilder("[");
        for(Profile p:local)out.append(out.length()>1?",":"").append(p.raw);
        for(Profile p:added)out.append(out.length()>1?",":"").append(p.raw);
        return out.append(']').toString();
    }
    static Profile find(List<Profile> profiles, String id){for(Profile p:profiles)if(p.id.equals(id))return p;return null;}
    /**
     * Every entry parse() would accept on its own, skipping the rest instead of refusing the whole list (a Replace
     * everything's carried records: one damaged saved scooter doesn't lose the others'). Each entry goes through parse()
     * alone, as a list of one (join adds the brackets), so the rules stay parse()'s; duplicate IDs are all kept. A list
     * that can't be split into entries gives none, so on its own this is never a guard: the owner-key guard
     * (KeyBackups.dropped) also guards every key in the text this leaves out (KeyBackups.salvaged).
     */
    static List<Profile> readable(Object items) {
        List<Profile> result=new ArrayList<>();
        if(!(items instanceof String))return result;
        List<String> raw;
        try{raw=BackupJson.elements((String)items,SPLIT_DEPTH);}catch(IOException unreadable){return result;}
        for(String element:raw){Profile p=one(element,false);if(p!=null)result.add(p);}
        return result;
    }
    /** One entry as parse() reads it in a list of its own (so MAX_DEPTH counts the list), or null if parse() refuses it. */
    private static Profile one(String element,boolean modelEvidence){
        List<Profile> one=Collections.singletonList(new Profile(null,null,null,0,null,null,element));
        try{return parse(join(one,Collections.<Profile>emptyList()),modelEvidence).get(0);}catch(IOException|RuntimeException refused){return null;}
    }
    /** A backup's copy of the saved list (backable): its text, the profiles in it, and how many saved entries it leaves out. */
    static final class Backable{final String items;final List<Profile> profiles;final int left;Backable(String items,List<Profile> profiles,int left){this.items=items;this.profiles=profiles;this.left=left;}}
    /**
     * The saved list as a backup holds it (BackupArchive.write): unchanged when a restore accepts it whole (parse() with
     * the model evidence a staged backup is read with); else every entry a restore accepts on its own, the first of each
     * ID, each as its exact text, and the rest left out. ScooterProfiles keeps an entry it can't read instead of deleting
     * it, so without this one such entry would stop every backup; the scooters and keys it can read are backed up, and the
     * Back up screen says some saved scooters can't be read (left). A list that can't be split gives none, all left out.
     */
    static Backable backable(Object items){
        if(!(items instanceof String))return new Backable(null,new ArrayList<>(),0);
        String text=(String)items;
        try{return new Backable(text,parse(text,true),0);}catch(IOException|RuntimeException notWhole){/* entry by entry */}
        List<String> raw;
        try{raw=BackupJson.elements(text,SPLIT_DEPTH);}catch(IOException|RuntimeException unsplit){return new Backable("[]",new ArrayList<>(),1);}
        List<Profile> kept=new ArrayList<>();Set<String> ids=new HashSet<>();int left=0;
        for(String element:raw){Profile p=kept.size()<MAX_PROFILES?one(element,true):null;if(p!=null&&ids.add(p.id))kept.add(p);else left++;}
        return new Backable(join(kept,Collections.<Profile>emptyList()),kept,left);
    }
    private static String text(Map<String,Object> p,String key){Object v=p.get(key);return v instanceof String?(String)v:"";}
}
