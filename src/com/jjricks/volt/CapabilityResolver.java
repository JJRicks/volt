package com.jjricks.volt;

import java.util.ArrayList;
import java.util.EnumSet;
import java.util.List;

/**
 * One explicit decision per feature: implementation support (from ModelRegistry), availability
 * now (model, runtime and state conditions) and evidence. Pure and Android-free; it never builds
 * a frame. Cached data never authorises: every decision needs this session's fresh status.
 */
public final class CapabilityResolver {
    public enum Support { KNOWN_ENCODING, UNKNOWN_MAPPING, INCOMPATIBLE }
    public enum Evidence { VOLT_VERIFIED, VOLT_LAB, OEM_MAPPED, SHARED_CONTRACT, LOCAL_TEST, NONE }
    public enum Precondition { FRESH_STATUS, STATIONARY, MOTION_REPORT, NO_WARNING, OWNER, UNLOCKED, BONDED, PIN_ENABLED, FIRMWARE_READ, FULL_PID }
    /**
     * REGION_RULE: since registry 17, only Top speed (maximum_speed) outside the official app's USA bucket, where the
     * official app shows no Top speed row. Every other regional rule stays a note.
     */
    public enum Reason { NONE, NOT_CONNECTED, STATUS_STALE, FIELD_ABSENT, VALUE_UNKNOWN, NO_CHOICES, BUSY, MOVING, NO_MOTION_REPORT,
        WARNING_ACTIVE, LOCKED, OWNER_ONLY, NEEDS_BOND, NEEDS_PIN, FIRMWARE_UNKNOWN, FIRMWARE_OLD, FULL_PID_NEEDED,
        IDENTITY_CONFLICT, MODEL_NOT_IDENTIFIED, MODEL_NOT_MAPPED, MODEL_EXCLUDED, REGION_RULE,
        PRODUCT_UNSUPPORTED, TRANSPORT_UNSUPPORTED, DISCOVERY_ACTIVE, TEST_ACTIVE,
        NOT_TESTABLE, RECORDING, NEEDS_REAL_SCOOTER, PARKED_UNCONFIRMED, NO_TEST }
    /**
     * The reason a change is refused while the scooter is switched off but answering (ScooterPowerState): every change
     * but the charging settings. No motion report, which a switched-off scooter never sends, so the reason is true and
     * keeps the control tappable so the tap says why (blockedByRide). Its words are the decision's own: a decision
     * marked switchedOff says "Turn the scooter on first" (ScooterOffWords.refusal), not "No motion report yet", so no
     * new Reason (and no change to the reasons' pinned English) is needed.
     */
    static final Reason OFF_REASON=Reason.NO_MOTION_REPORT;
    /** Status older than this is stale (BleController.ready() uses the same bound). */
    static final long STATUS_MAX_AGE_MS=7000;

    /** Plain data copied from BleController for one evaluation. */
    public static final class Runtime {
        public boolean simulation,ready,busy,stationary,motionSeen,warningActive,owner,bonded,pinEnabledFresh,discovery,test;
        /** The feature a guided test is exercising. While test is true every ordinary change reports TEST_ACTIVE; only that test's own writes pass. */
        public String testFeature="";
        /** A ride is being recorded; guided tests do not start or write then. */
        public boolean recording;
        /** The owner ticked "Scooter is parked" because no motion report has arrived this session. */
        public boolean parkedConfirmed;
        /** The running test is an Experimental controls try: its own writes use the try rule (decideTry), not the guided-test one. */
        public boolean testTry;
        /** The scooter is switched off but answering (ScooterPowerState): every change but the charging settings is refused. */
        public boolean scooterOff;
        /**
         * The scooter reports charging while scooterOff (ScooterPowerState.shownOff): its off words are suspended, so a
         * refusal says its plain reason, never "Turn the scooter on first". scooterOff itself, and so the charging
         * settings' waiver, stays the raw verdict.
         */
        public boolean offWordsSuspended;
        public long nowMs;
    }

    public static final class Decision {
        public final String feature; public final Support support; public final Reason reason;
        public final FeatureVariant variant;          // null unless KNOWN_ENCODING
        public final EnumSet<Precondition> preconditions;
        public final Evidence evidence; public final String oemNote; public final int registryVersion;
        public final ModelRegistry.Layer layer;
        /**
         * Refused because the scooter is switched off but answering (ScooterPowerState), not because of a ride: the row
         * says the off reason (rowRefusal), never "Stop to change" (parkedOnly), and a waiting Lock tap is refused
         * (LockTapQueue.gate) rather than held until the scooter is switched on.
         */
        public final boolean switchedOff;
        private final StatusFields status; private final int[] choices;
        Decision(String feature,ModelRegistry.Layer layer,ModelRegistry.Rule rule,Reason reason,StatusFields status,int[] choices){
            this(feature,layer,rule,reason,status,choices,false);
        }
        Decision(String feature,ModelRegistry.Layer layer,ModelRegistry.Rule rule,Reason reason,StatusFields status,int[] choices,boolean switchedOff){
            this.switchedOff=switchedOff;this.feature=feature;this.layer=layer;this.support=rule.support;this.reason=reason;this.variant=rule.variant;
            this.preconditions=EnumSet.copyOf(rule.preconditions);
            this.evidence=rule.evidence;this.oemNote=rule.oemNote;this.registryVersion=ModelRegistry.VERSION;
            this.status=status==null?StatusFields.NONE:status;this.choices=choices==null?new int[0]:choices;
        }
        public boolean available(){return support==Support.KNOWN_ENCODING&&reason==Reason.NONE;}
        /** An Experimental controls row: a known encoding with a Lab variant (decideExperimental decides when it may be tried). */
        public boolean experimental(){return support==Support.KNOWN_ENCODING&&variant!=null&&variant.lab;}
        /**
         * Refused only because the scooter is moving, has sent no motion report yet, or (lock) has a
         * warning. The UI keeps such a control tappable so the tap can say why; admission still refuses.
         */
        public boolean blockedByRide(){return support==Support.KNOWN_ENCODING&&(reason==Reason.MOVING||reason==Reason.NO_MOTION_REPORT||reason==Reason.WARNING_ACTIVE);}
        /**
         * Refused by the ride alone (blockedByRide, but not for a scooter switched off): a settings row greys out and says
         * "Stop to change". A switched-off scooter's control stays tappable (blockedByRide) but says its own reason.
         */
        /**
         * Whether a settings row stays tappable: available, a ride's refusal ("Stop to change"), or a switched-off
         * scooter's (the tap says "Turn the scooter on first"). Never written to while refused; the tap only explains.
         */
        public boolean rowTappable(){return available()||parkedOnly()||switchedOff;}
        public boolean parkedOnly(){return blockedByRide()&&!switchedOff;}
        /**
         * The words a settings row shows for its refusal (MainActivity.controlNote): the reason's own, except for a ride's
         * refusal (parkedOnly: "Stop to change" instead) and the short holds a row waits out (busy, stale status, a field not
         * read yet, no connection). Null when the row has nothing to say.
         */
        public String rowRefusal(){
            if(available()||parkedOnly()||reason==Reason.BUSY||reason==Reason.FIELD_ABSENT||reason==Reason.NOT_CONNECTED||reason==Reason.STATUS_STALE)return null;
            return reasonText();
        }
        /** Offered values (empty for a slider: use variant.min/max/step). */
        public int[] values(){return choices.clone();}
        public String[] labels(){String[] out=new String[choices.length];for(int i=0;i<choices.length;i++)out[i]=label(choices[i]);return out;}
        public String label(int v){return variant==null?Integer.toString(v):variant.label(v);}
        /**
         * The model's setting labelled Off (data): an offered choice, else one its variant shows without offering (group S's
         * energy recovery Off, left by a kept Experimental try, version 22), so Clean's circle reads it as off. Null where
         * neither has one. Only for drawing: allows() and values() still never offer or send a shown value.
         */
        public Integer offValue(){
            if(choices==null)return null;
            int[] shown=variant==null?new int[0]:variant.shownValues();
            for(int[] values:new int[][]{choices,shown})for(int v:values)if("Off".equals(label(v)))return v;
            return null;
        }
        /** Another model's variant label (never the UT5 MAX catalogue's), else null; speeds keep the rider's units. */
        public String oemLabel(int v){
            if(variant==null||variant.decode==FeatureVariant.Decode.UT5_FEATURE)return null;
            ScooterCommands.Feature f=ScooterCommands.find(feature);
            return UnitCode.KMH.code.equals(f==null?variant.unit:f.unit)?null:variant.label(v);
        }
        /** label(v) in the current language. */
        public Msg labelText(int v){return variant==null?Msg.verbatim(Fmt.integer(v)):variant.text(v);}
        /** labels() in the current language. */
        public Msg[] labelTexts(){Msg[] out=new Msg[choices.length];for(int i=0;i<choices.length;i++)out[i]=labelText(choices[i]);return out;}
        /** oemLabel(v) in the current language, or null where oemLabel is null. */
        public Msg oemText(int v){return oemLabel(v)==null?null:variant.text(v);}
        public boolean allows(int v){
            if(variant==null||!variant.allows(v))return false;
            if(!variant.dynamicChoices)return true;
            for(int c:choices)if(c==v)return true;return false;
        }
        /**
         * The reason rendered in the current language at call time, for a screen that shows it now. Text that is
         * logged (BleController.notice's event log and journal) or stored (ChargeScheduleController's status) takes
         * reasonMessage() instead and keeps its english() (plan R2).
         */
        public String reasonText(){return switchedOff?ScooterOffWords.refusal():text(reason);}
        /** reasonText() deferred: "" for no reason, else a Msg whose english() is what a log or a stored status keeps. */
        public CharSequence reasonMessage(){return switchedOff?ScooterOffWords.refusalMessage():message(reason);}
        /** variant.read(status) or null. */
        public Integer current(){return variant==null?null:variant.read(status);}
        @Override public String toString(){return feature+":"+support+"/"+reason+(variant==null?"":"/"+variant.id);}
    }

    private CapabilityResolver() {}

    /** The first failing condition sets the reason; the support level always comes from the registry. */
    public static Decision decide(String feature,DeviceDescriptor d,StatusFields s,Runtime rt){
        StatusFields status=s==null?StatusFields.NONE:s;
        ModelRegistry.Resolution r=ModelRegistry.resolve(d);
        ModelRegistry.Rule rule=ModelRegistry.rule(feature,d,r,status);
        // 1-2. Registry and model conditions (product, transport, identity, mapping, firmware, full PID).
        // Regional OEM UI policy is recorded as provenance; it refuses only Top speed (ModelRegistry version 17).
        if(rule.support!=Support.KNOWN_ENCODING||rule.reason!=Reason.NONE)return new Decision(feature,r.layer,rule,rule.reason,status,null);
        FeatureVariant v=rule.variant;
        if(rt==null||!rt.ready)return new Decision(feature,r.layer,rule,Reason.NOT_CONNECTED,status,v.choices(status));
        // Simulation keeps today's behaviour: ready, not busy, and the variant domain. It never builds frames.
        if(rt.simulation){
            int[] values=v.dynamicChoices&&status.accepted()?v.choices(status):v.values.clone();
            Reason simulated=rt.busy?Reason.BUSY:off(feature,rt)?OFF_REASON:Reason.NONE;
            return new Decision(feature,r.layer,rule,simulated,status,values,offRefused(feature,simulated,rt));
        }
        // 3. Runtime.
        Reason reason=Reason.NONE;int[] choices=null;
        if(rt.discovery)reason=Reason.DISCOVERY_ACTIVE;
        else if(rt.test)reason=Reason.TEST_ACTIVE;
        else if(rt.busy)reason=Reason.BUSY;
        else if(!status.fresh(rt.nowMs,STATUS_MAX_AGE_MS))reason=Reason.STATUS_STALE;
        else {
            Integer current=v.readable?v.read(status):null;
            if(v.readable&&current==null)reason=Reason.FIELD_ABSENT;
            // UT5 MAX keeps today's rule: only Lab rows refuse an out-of-domain readback (e.g. a 0 sentinel), so the owner can set a valid value.
            // A setting the variant shows but doesn't offer (a kick-start below 3 km/h outside the official app's USA bucket) is
            // known, not unknown: the row shows it and offers only the variant's values.
            else if(current!=null&&!v.allows(current)&&!v.shows(current)&&(r.layer!=ModelRegistry.Layer.UT5_MAX||v.lab))reason=Reason.VALUE_UNKNOWN;
            else {choices=v.choices(status);if(v.dynamicChoices&&choices.length==0)reason=Reason.NO_CHOICES;}
        }
        // 4. A scooter switched off (ScooterPowerState), then the preconditions. Switched off, the charging settings it still
        // takes don't wait for a motion report it will never send (ScooterPowerState.parkedWaivedWhileOff).
        if(reason==Reason.NONE&&off(feature,rt))reason=OFF_REASON;
        if(reason==Reason.NONE)reason=preconditions(waived(feature,rt)?withoutMotion(rule.preconditions):rule.preconditions,status,rt);
        return new Decision(feature,r.layer,rule,reason,status,choices==null?v.choices(status):choices,offRefused(feature,reason,rt));
    }

    /** Value-specific final check. Unlock (lock 0) follows the recovery contract instead of decide(). */
    public static Decision admit(String feature,int value,DeviceDescriptor d,StatusFields s,Runtime rt){
        StatusFields status=s==null?StatusFields.NONE:s;
        if(feature.equals("lock")&&value==0&&rt!=null&&!rt.simulation){
            // Recovery: an owner can always unlock offline. Supported layer, authenticated and ready,
            // the lock field present in a fresh status, and no pending change. No motion or warning checks.
            // Deliberately not refused while the scooter is switched off (rt.scooterOff): unlocking is the owner's recovery
            // path, which nothing else may close, and a switched-off scooter that still answers takes it (2.0.5 item 5).
            ModelRegistry.Resolution r=ModelRegistry.resolve(d);ModelRegistry.Rule rule=ModelRegistry.rule(feature,d,r,status);
            Reason reason=rule.support!=Support.KNOWN_ENCODING||rule.reason!=Reason.NONE?rule.reason
                :!rt.ready?Reason.NOT_CONNECTED:rt.busy?Reason.BUSY:!status.fresh(rt.nowMs,STATUS_MAX_AGE_MS)?Reason.STATUS_STALE
                :rule.variant.read(status)==null?Reason.FIELD_ABSENT:Reason.NONE;
            ModelRegistry.Rule recovery=rule.variant==null?rule:new ModelRegistry.Rule(rule.support,rule.reason,rule.evidence,rule.oemNote,EnumSet.of(Precondition.FRESH_STATUS),rule.variant);
            return new Decision(feature,r.layer,recovery,reason,status,rule.variant==null?null:rule.variant.values.clone());
        }
        Decision decision=decide(feature,d,status,rt);
        if(!decision.available())return decision;
        Reason reason=Reason.NONE;
        if(!decision.allows(value))reason=Reason.MODEL_EXCLUDED; // value outside this model's offered domain
        else if(!rt.simulation&&feature.equals("proximity_key")&&value==1){
            if(!rt.bonded)reason=Reason.NEEDS_BOND;else if(!rt.pinEnabledFresh)reason=Reason.NEEDS_PIN;
        }
        if(reason==Reason.NONE)return decision;
        ModelRegistry.Rule rule=new ModelRegistry.Rule(decision.support,Reason.NONE,decision.evidence,decision.oemNote,decision.preconditions,decision.variant);
        return new Decision(feature,decision.layer,rule,reason,status,decision.choices);
    }

    /**
     * Whether a guided test of this feature may run (and write) now. It uses the guided-test rule
     * (ModelRegistry.testRule), never the ordinary one, so a SHARED test variant enables no control.
     * Preconditions: a real connection, fresh status with the field present and inside the domain,
     * no pending change, no check, no ride recording, the rule's own conditions (unlocked, owner),
     * and stationary: a motion report showing it parked, or with none this session the owner's tick.
     */
    public static Decision decideTest(String feature,DeviceDescriptor d,StatusFields s,Runtime rt){
        StatusFields status=s==null?StatusFields.NONE:s;
        ModelRegistry.Resolution r=ModelRegistry.resolve(d);
        ModelRegistry.Rule rule=ModelRegistry.testRule(feature,d,r,status);
        if(rule.support!=Support.KNOWN_ENCODING||rule.reason!=Reason.NONE)return new Decision(feature,r.layer,rule,rule.reason,status,null);
        FeatureVariant v=rule.variant;
        Reason reason=Reason.NONE;int[] choices=null;
        if(rt==null||!rt.ready)reason=Reason.NOT_CONNECTED;
        else if(rt.simulation)reason=Reason.NEEDS_REAL_SCOOTER;
        else if(rt.discovery)reason=Reason.DISCOVERY_ACTIVE;
        else if(rt.test&&!feature.equals(rt.testFeature))reason=Reason.TEST_ACTIVE;
        else if(rt.busy)reason=Reason.BUSY;
        else if(rt.recording)reason=Reason.RECORDING;
        else if(!status.fresh(rt.nowMs,STATUS_MAX_AGE_MS))reason=Reason.STATUS_STALE;
        else {
            Integer current=v.read(status);
            if(current==null)reason=Reason.FIELD_ABSENT;
            else if(!v.allows(current))reason=Reason.VALUE_UNKNOWN;
            else {choices=v.choices(status);if(choices.length==0)reason=Reason.NO_CHOICES;}
        }
        if(reason==Reason.NONE&&off(feature,rt))reason=OFF_REASON;
        if(reason==Reason.NONE){
            EnumSet<Precondition> p=EnumSet.copyOf(rule.preconditions);p.remove(Precondition.STATIONARY);p.remove(Precondition.MOTION_REPORT);
            reason=preconditions(p,status,rt);
        }
        if(reason==Reason.NONE&&!rt.stationary)reason=rt.motionSeen?Reason.MOVING:rt.parkedConfirmed?Reason.NONE:Reason.PARKED_UNCONFIRMED;
        return new Decision(feature,r.layer,rule,reason,status,choices==null?v.choices(status):choices,offRefused(feature,reason,rt));
    }
    /** decideTest plus the value: it must be in the variant domain and, for dynamic choices, offered now. */
    public static Decision admitTest(String feature,int value,DeviceDescriptor d,StatusFields s,Runtime rt){
        Decision decision=decideTest(feature,d,s,rt);
        if(!decision.available()||decision.allows(value))return decision;
        return withReason(decision,Reason.MODEL_EXCLUDED);
    }

    /**
     * Whether a control may be tried from Experimental controls now. It uses the experimental rule
     * (ModelRegistry.experimentalRule), never the ordinary one, and only a Lab variant qualifies: an
     * offered control keeps its ordinary row and anything else stays refused. Beyond decide(): no
     * guided test at all, no ride or charge recording, the field present in a fresh status and inside
     * the variant domain or among the settings it shows (a readback is how the owner sees whether it took), then the rule's parked,
     * owner, unlocked and no-warning conditions. Simulation needs only ready, idle and not recording.
     */
    public static Decision decideExperimental(String feature,DeviceDescriptor d,StatusFields s,Runtime rt){
        StatusFields status=s==null?StatusFields.NONE:s;
        ModelRegistry.Resolution r=ModelRegistry.resolve(d);
        ModelRegistry.Rule rule=ModelRegistry.experimentalRule(feature,d,r,status);
        if(rule.support!=Support.KNOWN_ENCODING||rule.reason!=Reason.NONE)return new Decision(feature,r.layer,rule,rule.reason,status,null);
        // An offered (non-Lab) control is not an experiment here: refused outright, so a try decision is KNOWN only where it can be tried.
        if(rule.variant==null||!rule.variant.lab)return new Decision(feature,r.layer,new ModelRegistry.Rule(Support.INCOMPATIBLE,Reason.MODEL_EXCLUDED,Evidence.NONE,"",
            EnumSet.noneOf(Precondition.class),null),Reason.MODEL_EXCLUDED,status,null);
        return tryNow(feature,r,rule,status,rt);
    }
    /**
     * Whether a Help verify control (ModelRegistry.verifyRule: offered by the official app, not verified by Volt)
     * may be tried now, under the same conditions as an experimental try.
     */
    public static Decision decideVerify(String feature,DeviceDescriptor d,StatusFields s,Runtime rt){
        StatusFields status=s==null?StatusFields.NONE:s;
        ModelRegistry.Resolution r=ModelRegistry.resolve(d);
        ModelRegistry.Rule rule=ModelRegistry.verifyRule(feature,d,r,status);
        if(rule.support!=Support.KNOWN_ENCODING||rule.reason!=Reason.NONE)return new Decision(feature,r.layer,rule,rule.reason,status,null);
        return tryNow(feature,r,rule,status,rt);
    }
    /** An Experimental controls try of either group: the experimental decision where it has a Lab rule, else Help verify's; KNOWN_ENCODING only where a try is possible. */
    public static Decision decideTry(String feature,DeviceDescriptor d,StatusFields s,Runtime rt){
        Decision experimental=decideExperimental(feature,d,s,rt);
        if(experimental.experimental())return experimental;
        Decision verify=decideVerify(feature,d,s,rt);
        return verify.support==Support.KNOWN_ENCODING?verify:experimental;
    }
    /** decideTry plus the value: inside the variant's domain (and offered now, for dynamic choices). */
    public static Decision admitTry(String feature,int value,DeviceDescriptor d,StatusFields s,Runtime rt){
        Decision decision=decideTry(feature,d,s,rt);
        if(!decision.available()||decision.allows(value))return decision;
        return withReason(decision,Reason.MODEL_EXCLUDED);
    }
    /** The runtime part shared by both groups; only the running try's own writes pass while it runs. */
    private static Decision tryNow(String feature,ModelRegistry.Resolution r,ModelRegistry.Rule rule,StatusFields status,Runtime rt){
        FeatureVariant v=rule.variant;
        if(rt==null||!rt.ready)return new Decision(feature,r.layer,rule,Reason.NOT_CONNECTED,status,v.choices(status));
        if(rt.simulation){
            int[] values=v.dynamicChoices&&status.accepted()?v.choices(status):v.values.clone();
            Reason simulated=rt.busy?Reason.BUSY:rt.recording?Reason.RECORDING:off(feature,rt)?OFF_REASON:Reason.NONE;
            return new Decision(feature,r.layer,rule,simulated,status,values,offRefused(feature,simulated,rt));
        }
        Reason reason=Reason.NONE;int[] choices=null;
        if(rt.discovery)reason=Reason.DISCOVERY_ACTIVE;
        else if(rt.test&&!(rt.testTry&&feature.equals(rt.testFeature)))reason=Reason.TEST_ACTIVE;
        else if(rt.busy)reason=Reason.BUSY;
        else if(rt.recording)reason=Reason.RECORDING;
        else if(!status.fresh(rt.nowMs,STATUS_MAX_AGE_MS))reason=Reason.STATUS_STALE;
        else {
            Integer current=v.readable?v.read(status):null;
            if(current==null)reason=Reason.FIELD_ABSENT;
            // A setting the variant shows but doesn't offer (a kick-start below 3 km/h outside the official app's USA bucket,
            // perhaps kept from an earlier registry's try) is known: it can be tried up to an offered value or set back to one.
            // Only offered values are ever admitted (admitTry), so 0–2 km/h is never sent there.
            else if(!v.allows(current)&&!v.shows(current))reason=Reason.VALUE_UNKNOWN;
            else {choices=v.choices(status);if(v.dynamicChoices&&choices.length==0)reason=Reason.NO_CHOICES;}
        }
        if(reason==Reason.NONE&&off(feature,rt))reason=OFF_REASON;
        if(reason==Reason.NONE)reason=preconditions(rule.preconditions,status,rt);
        return new Decision(feature,r.layer,rule,reason,status,choices==null?v.choices(status):choices,offRefused(feature,reason,rt));
    }
    /** decideExperimental plus the value: inside the Lab variant's domain (and offered now, for dynamic choices). */
    public static Decision admitExperimental(String feature,int value,DeviceDescriptor d,StatusFields s,Runtime rt){
        Decision decision=decideExperimental(feature,d,s,rt);
        if(!decision.available()||decision.allows(value))return decision;
        return withReason(decision,Reason.MODEL_EXCLUDED);
    }

    /**
     * Whether the connected owner may release this scooter now (OwnerRelease, feature OwnerRelease.KEY). Every supported
     * layer: the official app sends the release from its device page for any model, so it has no registry row. It needs a
     * real scooter (never the simulator), a ready owner-authenticated link, no running check or guided test, no change in
     * flight, no recording, fresh status, the owner role, and a motion report showing the scooter parked (as every parked
     * control: MOVING while it moves, NO_MOTION_REPORT before any report).
     */
    public static Decision decideRelease(DeviceDescriptor d,StatusFields s,Runtime rt){
        StatusFields status=s==null?StatusFields.NONE:s;
        ModelRegistry.Resolution r=ModelRegistry.resolve(d);
        EnumSet<Precondition> p=EnumSet.of(Precondition.FRESH_STATUS,Precondition.STATIONARY,Precondition.MOTION_REPORT,Precondition.OWNER);
        Reason refused=r.layer==ModelRegistry.Layer.UNSUPPORTED_PRODUCT?Reason.PRODUCT_UNSUPPORTED
            :r.layer==ModelRegistry.Layer.UNSUPPORTED_TRANSPORT?Reason.TRANSPORT_UNSUPPORTED:Reason.NONE;
        Support support=refused==Reason.NONE?Support.KNOWN_ENCODING:Support.INCOMPATIBLE;
        Evidence evidence=refused==Reason.NONE?Evidence.OEM_MAPPED:Evidence.NONE;
        ModelRegistry.Rule rule=new ModelRegistry.Rule(support,refused,evidence,null,p,null);
        Reason reason;
        if(refused!=Reason.NONE)reason=refused;
        else if(rt==null||!rt.ready)reason=Reason.NOT_CONNECTED;
        else if(rt.simulation)reason=Reason.NEEDS_REAL_SCOOTER;
        else if(rt.discovery)reason=Reason.DISCOVERY_ACTIVE;
        else if(rt.test)reason=Reason.TEST_ACTIVE;
        else if(rt.busy)reason=Reason.BUSY;
        else if(rt.recording)reason=Reason.RECORDING;
        else if(!status.fresh(rt.nowMs,STATUS_MAX_AGE_MS))reason=Reason.STATUS_STALE;
        else if(off(OwnerRelease.KEY,rt))reason=OFF_REASON;
        else reason=preconditions(p,status,rt);
        return new Decision(OwnerRelease.KEY,r.layer,rule,reason,status,null,offRefused(OwnerRelease.KEY,reason,rt));
    }

    /** The same decision with another reason (MutationGate's request-level rules). */
    static Decision withReason(Decision d,Reason reason){
        ModelRegistry.Rule rule=new ModelRegistry.Rule(d.support,Reason.NONE,d.evidence,d.oemNote,d.preconditions,d.variant);
        return new Decision(d.feature,d.layer,rule,reason,d.status,d.choices,d.switchedOff&&reason==d.reason);
    }

    /**
     * Catalogue order, then the OEM-only controls this model's registry maps (KNOWN_ENCODING, so
     * offered whatever the runtime reason), then "clock_sync". OEM-only keys the model does not map
     * are left out rather than listed as refused: a UT5 MAX, shared or unmapped model has no such
     * control, and its list (and report) stays exactly what it was.
     */
    public static List<Decision> all(DeviceDescriptor d,StatusFields s,Runtime rt){
        List<Decision> out=new ArrayList<>();
        for(ScooterCommands.Feature f:ScooterCommands.catalog())out.add(decide(f.key,d,s,rt));
        for(ScooterCommands.Feature f:ScooterCommands.oemOnly()){Decision decision=decide(f.key,d,s,rt);if(decision.support==Support.KNOWN_ENCODING)out.add(decision);}
        out.add(decide("clock_sync",d,s,rt));
        return out;
    }

    /** Refused because the scooter is switched off: all but ScooterPowerState.usableWhileOff (the charging settings). */
    private static boolean off(String feature,Runtime rt){return rt!=null&&rt.scooterOff&&!ScooterPowerState.usableWhileOff(feature);}
    /** This reason came from the switched-off check: the off check runs before the preconditions, so OFF_REASON with off() true is its own. */
    private static boolean offRefused(String feature,Reason reason,Runtime rt){return reason==OFF_REASON&&off(feature,rt)&&!rt.offWordsSuspended;}
    /** Switched off, a charging setting needs no motion report (ScooterPowerState.parkedWaivedWhileOff); ordinary changes only. */
    private static boolean waived(String feature,Runtime rt){return rt!=null&&rt.scooterOff&&ScooterPowerState.parkedWaivedWhileOff(feature);}
    private static EnumSet<Precondition> withoutMotion(EnumSet<Precondition> p){EnumSet<Precondition> out=EnumSet.copyOf(p);out.remove(Precondition.STATIONARY);out.remove(Precondition.MOTION_REPORT);return out;}

    /**
     * BleController.refused's notice before a motion report (NO_MOTION_REPORT, which is also OFF_REASON): never "Bring
     * the scooter to a stop first", which the UT5 MAX used to say here and which an owner of a parked or switched-off
     * scooter read as wrong (2.0.5 item 5). The UT5 MAX says it is waiting for the scooter's speed once that has its
     * words (ScooterOffWords.waitingForSpeed); until then, and on other models, the reason's own "No motion report yet".
     */
    static CharSequence noMotionNotice(Decision d,boolean ut5){
        if(d.switchedOff)return d.reasonMessage();
        CharSequence waiting=ut5&&d.reason==Reason.NO_MOTION_REPORT?ScooterOffWords.waitingForSpeed():null;
        return waiting!=null?waiting:d.reasonMessage();
    }

    private static Reason preconditions(EnumSet<Precondition> p,StatusFields s,Runtime rt){
        if(p.contains(Precondition.OWNER)&&!rt.owner)return Reason.OWNER_ONLY;
        if(p.contains(Precondition.STATIONARY)&&!rt.stationary)return rt.motionSeen?Reason.MOVING:Reason.NO_MOTION_REPORT;
        if(p.contains(Precondition.NO_WARNING)&&rt.warningActive)return Reason.WARNING_ACTIVE;
        if(p.contains(Precondition.UNLOCKED)){Integer lock=s.u8(2);if(lock==null||lock!=0)return Reason.LOCKED;}
        return Reason.NONE;
    }

    /** Short UI copy, deferred: "" for NONE, else a Msg (its english() is what logs keep). */
    public static CharSequence message(Reason reason){
        switch(reason){
            case NONE: return "";
            case NOT_CONNECTED: return M.controlsReasonNotConnected();
            case STATUS_STALE: return M.controlsReasonStatusStale();
            case FIELD_ABSENT: return M.commonNotReported();
            case VALUE_UNKNOWN: return M.controlsReasonValueUnknown();
            case NO_CHOICES: return M.controlsReasonNoChoices();
            case BUSY: return M.controlsReasonBusy();
            case MOVING: return M.controlsReasonMoving();
            case NO_MOTION_REPORT: return M.controlsReasonNoMotionReport();
            case WARNING_ACTIVE: return M.controlsReasonWarningActive();
            case LOCKED: return M.controlsReasonLocked();
            case OWNER_ONLY: return M.controlsReasonOwnerOnly();
            case NEEDS_BOND: return M.controlsReasonNeedsBond();
            case NEEDS_PIN: return M.controlsReasonNeedsPin();
            case FIRMWARE_UNKNOWN: return M.controlsReasonFirmwareUnknown();
            case FIRMWARE_OLD: return M.controlsReasonFirmwareOld();
            case FULL_PID_NEEDED: case MODEL_NOT_IDENTIFIED: return M.controlsReasonIdentifyModel();
            case IDENTITY_CONFLICT: return M.controlsReasonIdentityConflict();
            case MODEL_NOT_MAPPED: return M.controlsReasonModelNotMapped();
            case MODEL_EXCLUDED: return M.controlsReasonModelExcluded();
            case REGION_RULE: return M.controlsReasonRegionRule();
            case PRODUCT_UNSUPPORTED: case TRANSPORT_UNSUPPORTED: return M.controlsReasonUnsupported();
            case DISCOVERY_ACTIVE: return M.controlsReasonDiscoveryActive();
            case TEST_ACTIVE: return M.controlsReasonTestActive();
            case NOT_TESTABLE: return M.controlsReasonNotTestable();
            case RECORDING: return M.controlsReasonRecording();
            case NEEDS_REAL_SCOOTER: return M.controlsReasonNeedsRealScooter();
            case PARKED_UNCONFIRMED: return M.controlsReasonParkedUnconfirmed();
            case NO_TEST: return M.controlsReasonNoTest();
            default: return "";
        }
    }

    /** Short UI copy in the current language. */
    static String text(Reason reason){return message(reason).toString();}
}
