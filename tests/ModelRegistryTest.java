package com.jjricks.volt;

import java.util.HashSet;
import java.util.Set;

/** Layer resolution, prefix precedence, provenance-limited rules and UT5-only model assumptions. */
public final class ModelRegistryTest {
    private static int assertions;
    public static void main(String[] args) throws Exception {
        // Touch the registry before ScooterCommands so a static-initialiser cycle would show here.
        check(ModelRegistry.resolve(advertised("25381")).layer==ModelRegistry.Layer.UT5_MAX&&ModelRegistry.variant("clock_sync",advertised("25381"),null,null)==ModelRegistry.CLOCK
            &&ModelRegistry.variant("lock",advertised("25381"),null,null).id.equals("lock.ut5"),"Registry initialises first");
        tables(); layers(); ut5Identity(); helpers(); assumptions(); rules(); testedModels(); namedOnly(); gt3Report(); waitingPhotos(); ownerAnswers(); catalog(); noChargeLimit();
        System.out.println("ModelRegistry tests passed: "+assertions+" assertions");
    }

    static DeviceDescriptor serial(String serial){return DeviceDescriptor.of(serial,"",0,null,false,DeviceDescriptor.Transport.STANDARD,0);}
    static DeviceDescriptor advertised(String pid){return DeviceDescriptor.of("",pid,1,null,false,DeviceDescriptor.Transport.STANDARD,0);}
    static DeviceDescriptor both(String serial,String pid){return DeviceDescriptor.of(serial,pid,1,null,false,DeviceDescriptor.Transport.STANDARD,0);}
    private static ModelRegistry.Layer layer(DeviceDescriptor d){return ModelRegistry.resolve(d).layer;}

    private static void tables() {
        Set<String> listed=new HashSet<>();for(String p:ModelRegistry.LISTED)check(listed.add(p),"Unique literal "+p);
        check(listed.size()==87,"87 OEM literals");
        Set<String> grouped=new HashSet<>();
        for(String[] group:new String[][]{ModelRegistry.Q,ModelRegistry.O,ModelRegistry.P,ModelRegistry.G,ModelRegistry.H,ModelRegistry.K,ModelRegistry.C,ModelRegistry.B,
                ModelRegistry.L,ModelRegistry.S,ModelRegistry.D,ModelRegistry.E,ModelRegistry.R,ModelRegistry.M,ModelRegistry.LEGACY_T,ModelRegistry.NOT_I_EXTRA,
                ModelRegistry.GOLF,ModelRegistry.OTHER_TRANSPORT,ModelRegistry.EXO,ModelRegistry.SINGLE})
            for(String p:group){check(listed.contains(p),"Group member is listed: "+p);grouped.add(p);}
        check(grouped.equals(listed),"Groups and single literals cover every listed ID");
        check(!ModelRegistry.oemListed("39991")&&!ModelRegistry.oemListed("")&&!ModelRegistry.oemListed("253")&&ModelRegistry.oemListed("25851"),"Unknown and short IDs are unlisted");
        check(ModelRegistry.longestPrefix("24169",ModelRegistry.LISTED).equals("2416"),"Prefix matching, never exact literals");
    }

    private static void layers() {
        ModelRegistry.Resolution ld=ModelRegistry.resolve(advertised("27361"));check(ld.layer==ModelRegistry.Layer.UNSUPPORTED_TRANSPORT&&ld.matchedPrefix.equals("27361"),"LD e-bike");
        check(layer(advertised("27391"))==ModelRegistry.Layer.UNSUPPORTED_TRANSPORT,"Digitech e-bike");
        check(layer(advertised("27681"))==ModelRegistry.Layer.UNSUPPORTED_PRODUCT,"Exo by ID");
        ModelRegistry.Resolution golf=ModelRegistry.resolve(advertised("24351"));check(golf.layer==ModelRegistry.Layer.UNSUPPORTED_PRODUCT&&golf.matchedPrefix.equals("2435"),"Golf");
        check(layer(DeviceDescriptor.of("Q2443ZZ9US7777777","",0,null,false,DeviceDescriptor.Transport.EXO,0))==ModelRegistry.Layer.UNSUPPORTED_PRODUCT,"Exo transport");
        for(DeviceDescriptor.Transport t:new DeviceDescriptor.Transport[]{DeviceDescriptor.Transport.LD_EBIKE,DeviceDescriptor.Transport.DIGITECH_EBIKE,DeviceDescriptor.Transport.UNVERIFIED})
            check(layer(DeviceDescriptor.of("X2538-SYNTHETIC","",0,null,false,t,0))==ModelRegistry.Layer.UNSUPPORTED_TRANSPORT,"Non-standard transport "+t);
        check(layer(advertised("25381"))==ModelRegistry.Layer.UT5_MAX&&layer(serial("X2538-SYNTHETIC"))==ModelRegistry.Layer.UT5_MAX,"UT5 MAX advertised and serial-only");
        check(layer(serial("Q2538ZZ9US7777777"))==ModelRegistry.Layer.UT5_MAX&&layer(serial("Q2538ZZ9DE7777777"))==ModelRegistry.Layer.UT5_MAX,"Every 2538 region is UT5 MAX");
        ModelRegistry.Resolution q=ModelRegistry.resolve(advertised("25471"));check(q.layer==ModelRegistry.Layer.OEM_GROUP&&q.matchedPrefix.equals("2547"),"Listed advertised ID is an OEM group");
        check(layer(serial("Q2443ZZ9US7777777"))==ModelRegistry.Layer.SHARED,"Serial-only non-2538 is shared (provenance rule)");
        check(layer(advertised("39991"))==ModelRegistry.Layer.SHARED&&layer(serial(""))==ModelRegistry.Layer.SHARED&&layer(null)==ModelRegistry.Layer.SHARED,"Unknown and unidentified are shared");
        ModelRegistry.Resolution conflict=ModelRegistry.resolve(both("Q2547ZZ9US7777777","25381"));
        check(conflict.layer==ModelRegistry.Layer.SHARED&&conflict.conflict&&conflict.note.equals("Model ID mismatch"),"Advertised 2538x + serial 2547 is a shared conflict");
        check(layer(both("Q2401ZZ9US7777777","24431"))==ModelRegistry.Layer.SHARED,"Listed advertised ID with a conflicting serial is shared");
        check(layer(both("Q2443ZZ9US7777777","24431"))==ModelRegistry.Layer.OEM_GROUP,"Matching advertised + serial is an OEM group");
        check(layer(DeviceDescriptor.simulated("",0))==ModelRegistry.Layer.UT5_MAX&&layer(DeviceDescriptor.simulated("24431",0))==ModelRegistry.Layer.OEM_GROUP
            &&layer(DeviceDescriptor.simulated("39991",0))==ModelRegistry.Layer.SHARED,"Simulated models resolve the same way");
    }

    /**
     * A model with no charge limit at all (README #613: the GT3 Max's time tile read "To 100% if uncapped"): only where
     * the official app hides the control. A model with a limit, one whose full ID decides it, and an unknown or
     * unidentified model keep an unknown cutoff.
     */
    private static void noChargeLimit() {
        check(ModelRegistry.noChargeLimit(advertised("24182"))&&ModelRegistry.noChargeLimit(DeviceDescriptor.simulated("24182",0)),"The GT3 Max has no charge limit");
        check(ModelRegistry.noChargeLimit(both("Q2418ZZ9ES7777777","24182")),"The GT3 Max with its own serial too");
        check(!ModelRegistry.noChargeLimit(both("Q2345ZZ9ES7777777","24182")),"A serial that disagrees with the advertised ID: the model isn't known, nor its cutoff");
        check(!ModelRegistry.noChargeLimit(advertised("25381"))&&!ModelRegistry.noChargeLimit(serial("X2538-SYNTHETIC"))&&!ModelRegistry.noChargeLimit(DeviceDescriptor.simulated("",0)),
            "The UT5 MAX has a charge limit, read or not");
        check(!ModelRegistry.noChargeLimit(advertised("24431"))&&!ModelRegistry.noChargeLimit(DeviceDescriptor.simulated("24431",0)),"The official app's charge family has one");
        check(!ModelRegistry.noChargeLimit(advertised("2543"))&&!ModelRegistry.noChargeLimit(advertised("25431"))&&ModelRegistry.noChargeLimit(advertised("25432")),
            "A fifth-digit model: unknown until the full ID is read, then its own answer");
        check(!ModelRegistry.noChargeLimit(advertised("39991"))&&!ModelRegistry.noChargeLimit(DeviceDescriptor.simulated("39991",0))&&!ModelRegistry.noChargeLimit(serial("Q2443ZZ9US7777777"))
            &&!ModelRegistry.noChargeLimit(serial(""))&&!ModelRegistry.noChargeLimit(null),"An unknown or unidentified model keeps an unknown cutoff");
        check(!ModelRegistry.noChargeLimit(advertised("24351"))&&!ModelRegistry.noChargeLimit(advertised("27361")),"An unsupported product or transport is not a no-limit model");
    }

    /** Owner decision: a serial-2538 profile always keeps the UT5 MAX layer; a mismatch is diagnostic only. */
    private static void ut5Identity() {
        ModelRegistry.Resolution mismatch=ModelRegistry.resolve(both("Q2538ZZ9US7777777","24431"));
        check(mismatch.layer==ModelRegistry.Layer.UT5_MAX&&mismatch.conflict&&mismatch.note.equals("Model ID mismatch"),"Owner UT5 MAX is never demoted by an advertised mismatch");
        ModelRegistry.Resolution agree=ModelRegistry.resolve(both("Q2538ZZ9US7777777","25381"));check(agree.layer==ModelRegistry.Layer.UT5_MAX&&!agree.conflict&&agree.note.isEmpty(),"Matching UT5 MAX");
        check(layer(both("Q2538ZZ9US7777777","27361"))==ModelRegistry.Layer.UNSUPPORTED_TRANSPORT,"Transport checks still come first");
        check(layer(both("Q2538ZZ9US7777777","24351"))==ModelRegistry.Layer.UNSUPPORTED_PRODUCT,"Product checks still come first");
    }

    private static void helpers() {
        check(ModelRegistry.longestPrefix("27361",new String[]{"2736","27361"}).equals("27361")&&ModelRegistry.longestPrefix("2",new String[]{"27"}).isEmpty(),"Most specific prefix wins");
        check(ModelRegistry.any(advertised("24431"),ModelRegistry.S)&&!ModelRegistry.any(serial("Q2443ZZ9US7777777"),ModelRegistry.S),"Group rules test only the advertised ID");
        check(ModelRegistry.endsWith(serial("Q2543ZZ9US7777777"),'1')==ModelRegistry.Tri.UNKNOWN,"endsWith on a serial-only PID is UNKNOWN");
        check(ModelRegistry.endsWith(advertised("2543"),'1')==ModelRegistry.Tri.UNKNOWN,"endsWith needs five digits");
        check(ModelRegistry.endsWith(advertised("25431"),'1')==ModelRegistry.Tri.YES&&ModelRegistry.endsWith(advertised("25432"),'1')==ModelRegistry.Tri.NO,"Fifth digit");
        DeviceDescriptor noFirmware=advertised("24011");
        check(ModelRegistry.meterBelow(noFirmware,"2.0.1.2")==ModelRegistry.Tri.UNKNOWN&&ModelRegistry.meterAtMost(noFirmware,"2.0.0.4")==ModelRegistry.Tri.UNKNOWN,"No session firmware is UNKNOWN");
        DeviceDescriptor.Firmware fw=DeviceDescriptor.Firmware.fromTelemetry("2.0.1.2",null,null,null,null,5);
        check(ModelRegistry.meterBelow(noFirmware.withFirmware(fw,false),"2.0.1.3")==ModelRegistry.Tri.UNKNOWN,"Stored firmware never authorises");
        DeviceDescriptor read=noFirmware.withFirmware(fw,true);
        check(ModelRegistry.meterBelow(read,"2.0.1.2")==ModelRegistry.Tri.NO&&ModelRegistry.meterBelow(read,"2.0.1.3")==ModelRegistry.Tri.YES,"Exclusive edge");
        check(ModelRegistry.meterAtMost(read,"2.0.1.2")==ModelRegistry.Tri.YES&&ModelRegistry.meterAtMost(read,"2.0.1.1")==ModelRegistry.Tri.NO,"Inclusive edge");
        DeviceDescriptor ten=noFirmware.withFirmware(DeviceDescriptor.Firmware.fromTelemetry("2.0.10.0",null,null,null,null,5),true);
        check(ModelRegistry.meterBelow(ten,"2.0.2.0")==ModelRegistry.Tri.YES,"Lexicographic quirk is kept: 2.0.10.0 is below 2.0.2.0");
        DeviceDescriptor raw=noFirmware.withFirmware(DeviceDescriptor.Firmware.fromTelemetry("32 30 (raw)","1.0.0.0",null,null,null,5),true);
        check(ModelRegistry.meterBelow(raw,"9")==ModelRegistry.Tri.UNKNOWN,"Unreadable meter version is UNKNOWN");
    }

    /** The N65i (22131) a tester checked: its name and photo, and only its checked controls become Volt-verified. */
    private static void testedModels() {
        DeviceDescriptor n65i=advertised("22131"),family=advertised("22132"),serialOnly=serial("Q2213ZZ9US7777777");
        check(layer(n65i)==ModelRegistry.Layer.OEM_GROUP,"The N65i resolves to its OEM group");
        check(ModelRegistry.modelName(n65i).equals("N65i")&&ModelRegistry.modelLine(n65i).equals("N65i")&&ModelRegistry.photo(n65i).equals("n65i")
            &&ModelRegistry.showsPhoto(n65i),"N65i name, model line and photo");
        check(ModelRegistry.modelName(family).isEmpty()&&ModelRegistry.modelName(serialOnly).isEmpty()&&!ModelRegistry.showsPhoto(family)
            &&!ModelRegistry.showsPhoto(serialOnly),"Only the exact advertised Model ID a tester checked is named");
        check(ModelRegistry.ratedWh(n65i)==null&&ModelRegistry.chargeReferenceProduct(n65i)==-1&&!ModelRegistry.ut5Max(n65i),"No UT5 MAX assumptions reach the N65i");
        for(String f:new String[]{"lock","display_units","headlight","auto_sensor"}){
            ModelRegistry.Rule r=ModelRegistry.rule(f,n65i,null,null);
            check(r.support==CapabilityResolver.Support.KNOWN_ENCODING&&r.evidence==CapabilityResolver.Evidence.VOLT_VERIFIED
                &&r.variant==ModelRegistry.rule(f,family,null,null).variant,"Tester-checked "+f+" is Volt-verified with the same encoding");
        }
        check(ModelRegistry.rule("lock",family,null,null).evidence==CapabilityResolver.Evidence.SHARED_CONTRACT
            &&ModelRegistry.rule("headlight",family,null,null).evidence==CapabilityResolver.Evidence.OEM_MAPPED,"Unchecked family members keep their evidence");
        check(ModelRegistry.rule("cruise_control",n65i,null,null).evidence==CapabilityResolver.Evidence.OEM_MAPPED
            &&ModelRegistry.rule("energy_recovery",n65i,null,null).evidence==CapabilityResolver.Evidence.OEM_MAPPED,"Unchecked N65i controls stay OEM-mapped");
        check(ModelRegistry.rule("traction_control",n65i,null,null).support==ModelRegistry.rule("traction_control",family,null,null).support,
            "Verification never makes an excluded control available");
        DeviceDescriptor matching=both("Q2213ZZ9US7777777","22131"),conflicting=both("Q2443ZZ9US7777777","22131");
        check(!ModelRegistry.resolve(matching).conflict&&ModelRegistry.modelName(matching).equals("N65i")
            &&ModelRegistry.rule("lock",matching,null,null).evidence==CapabilityResolver.Evidence.VOLT_VERIFIED,"A serial that agrees keeps the N65i identity");
        check(ModelRegistry.resolve(conflicting).conflict&&ModelRegistry.modelName(conflicting).isEmpty()&&ModelRegistry.photo(conflicting).isEmpty()
            &&!ModelRegistry.modelLine(conflicting).equals("N65i")
            &&ModelRegistry.rule("lock",conflicting,null,null).evidence==CapabilityResolver.Evidence.SHARED_CONTRACT,"A conflicting serial gets no tested-model name, photo or evidence");
    }

    /** The ST3 Pro is named and pictured from the protocol reference, with nothing verified. */
    private static void namedOnly() {
        DeviceDescriptor st3=advertised("23452"),sibling=advertised("23451");
        check(layer(st3)==ModelRegistry.Layer.OEM_GROUP&&ModelRegistry.modelName(st3).equals("ST3 Pro")&&ModelRegistry.modelLine(st3).equals("ST3 Pro")
            &&ModelRegistry.photo(st3).equals("st3pro"),"ST3 Pro name, line and photo");
        check(ModelRegistry.modelName(sibling).isEmpty()&&ModelRegistry.photo(sibling).isEmpty(),"Another regional ID stays unnamed until it is reported");
        check(ModelRegistry.rule("lock",st3,null,null).evidence==CapabilityResolver.Evidence.SHARED_CONTRACT,"Naming verifies nothing: the shared lock keeps its evidence");
        for(String f:new String[]{"headlight","auto_sensor","cruise_control","energy_recovery"}){
            ModelRegistry.Rule named=ModelRegistry.rule(f,st3,null,null),plain=ModelRegistry.rule(f,sibling,null,null);
            check(named.evidence==plain.evidence&&named.support==plain.support&&named.variant==plain.variant,"Naming changes no rule: "+f);
        }
        // A French owner verified these (changed, read back, seen, restored): same mapping, now Volt-verified.
        for(String f:new String[]{"display_units","turn_sound","range_algorithm"}){
            ModelRegistry.Rule named=ModelRegistry.rule(f,st3,null,null),plain=ModelRegistry.rule(f,sibling,null,null);
            check(named.evidence==CapabilityResolver.Evidence.VOLT_VERIFIED&&plain.evidence==CapabilityResolver.Evidence.OEM_MAPPED
                &&named.support==plain.support&&named.variant==plain.variant,"Owner-verified on the ST3 Pro only: "+f);
        }
        // Traction control is in the official app's map for the ST3 Pro's group (version 18); its owners' tries make it Volt-verified there only.
        ModelRegistry.Rule tcs=ModelRegistry.rule("traction_control",st3,null,null),tcsSibling=ModelRegistry.rule("traction_control",sibling,null,null);
        check(tcs.support==CapabilityResolver.Support.KNOWN_ENCODING&&tcs.evidence==CapabilityResolver.Evidence.VOLT_VERIFIED&&tcs.variant==ModelRegistry.OEM_TCS
            &&!tcs.variant.lab,"ST3 Pro traction control is a verified control with the official encoding");
        check(tcsSibling.support==CapabilityResolver.Support.KNOWN_ENCODING&&tcsSibling.evidence==CapabilityResolver.Evidence.OEM_MAPPED&&tcsSibling.variant==tcs.variant,
            "A sibling ID has the same OEM-mapped row, not verified");
        check(ModelRegistry.reported(st3)&&ReportInvite.model(st3).isEmpty(),"A US owner's report confirmed the ST3 Pro: it is reported and no longer offered");
        // Its owner answered the drive modes (Walk 11, Drive 2, Sport 3): a table of its own, on the exact ID only, without
        // the GT5 Max owner's Sport 5 (5 is also this model's Turbo acceleration value).
        int st3Modes=ModelRegistry.driveModeLabelProduct(st3);
        check(st3Modes==23452&&"WALK".equals(Telemetry.drivingModeLabel(st3Modes,11.0))&&"DRIVE".equals(Telemetry.drivingModeLabel(st3Modes,2.0))
            &&"SPORT".equals(Telemetry.drivingModeLabel(st3Modes,3.0))&&"4 (raw)".equals(Telemetry.drivingModeLabel(st3Modes,4.0))
            &&"5 (raw)".equals(Telemetry.drivingModeLabel(st3Modes,5.0)),
            "ST3 Pro drive modes read WALK, DRIVE and SPORT from its owner's answer; 4, 5 and other codes stay raw");
        check(ModelRegistry.driveModeLabelProduct(sibling)==0&&ModelRegistry.driveModeLabelProduct(sibling.withOwnerModel("ST3 Pro"))==0
            &&"11 (raw)".equals(Telemetry.drivingModeLabel(ModelRegistry.driveModeLabelProduct(sibling),11.0)),
            "An ST3 Pro sibling ID keeps raw drive-mode codes, even with an owner's ST3 Pro answer");
        // The GT5 Max: named from an owner's report (25462, EU), so it is reported and no longer offered the report.
        DeviceDescriptor gt5=advertised("25462"),gt5Sibling=advertised("25461");
        check(layer(gt5)==ModelRegistry.Layer.OEM_GROUP&&ModelRegistry.modelName(gt5).equals("GT5 Max")&&ModelRegistry.modelLine(gt5).equals("GT5 Max")
            &&ModelRegistry.photo(gt5).equals("gt5max")&&ModelRegistry.showsPhoto(gt5),"GT5 Max name, line and photo");
        check(ModelRegistry.modelName(gt5Sibling).isEmpty()&&ModelRegistry.photo(gt5Sibling).isEmpty(),"Another GT5-group ID stays unnamed until it is reported");
        for(String f:new String[]{"lock","start_speed","display_units","energy_recovery","maximum_speed"}){
            ModelRegistry.Rule named=ModelRegistry.rule(f,gt5,null,null),plain=ModelRegistry.rule(f,gt5Sibling,null,null);
            check(named.evidence==plain.evidence&&named.support==plain.support&&named.variant==plain.variant,"Naming the GT5 Max changes no rule: "+f);
        }
        // Its owner reported cruise control works (hidden by region in the official app); only that row becomes verified.
        ModelRegistry.Rule cruise=ModelRegistry.rule("cruise_control",gt5,null,null),siblingCruise=ModelRegistry.rule("cruise_control",gt5Sibling,null,null);
        check(cruise.support==CapabilityResolver.Support.KNOWN_ENCODING&&cruise.evidence==CapabilityResolver.Evidence.VOLT_VERIFIED
            &&cruise.variant==siblingCruise.variant&&siblingCruise.evidence==CapabilityResolver.Evidence.OEM_MAPPED,"GT5 Max cruise control is verified, on the same variant; its sibling's stays OEM-mapped");
        check(ModelRegistry.reported(gt5)&&ReportInvite.model(gt5).isEmpty()&&!ReportInvite.model(gt5Sibling).isEmpty(),"The GT5 Max is reported; its unreported siblings are still offered");
        check(ModelRegistry.driveModeLabelProduct(gt5)==25462&&ModelRegistry.driveModeLabelProduct(gt5Sibling)==0,
            "The GT5 Max's reported drive-mode codes get names; its unreported sibling's stay raw");
        check(ModelRegistry.driveModeLabelProduct(advertised("22131"))==25462&&ModelRegistry.driveModeLabelProduct(advertised("22132"))==0
            &&ModelRegistry.driveModeLabelProduct(advertised("22131").withOwnerModel("GT5 Max"))==25462&&ModelRegistry.driveModeLabelProduct(advertised("23451").withOwnerModel("N65i"))==0,
            "The N65i (exact ID) uses the GT5 Max names; an owner's model answer never names modes");
        // The UT5 Ultra X: named from an owner's report (25852, US, 2585 group); its sibling stays unnamed.
        DeviceDescriptor ultra=advertised("25852"),ultraSibling=advertised("25851");
        check(layer(ultra)==ModelRegistry.Layer.OEM_GROUP&&ModelRegistry.modelName(ultra).equals("UT5 Ultra X")&&ModelRegistry.modelLine(ultra).equals("UT5 Ultra X")
            &&ModelRegistry.photo(ultra).equals("ut5ultrax")&&ModelRegistry.showsPhoto(ultra),"UT5 Ultra X name, line and photo");
        check(ModelRegistry.modelName(ultraSibling).isEmpty()&&ModelRegistry.photo(ultraSibling).isEmpty(),"Another 2585-group ID stays unnamed until it is reported");
        for(String f:new String[]{"lock","maximum_speed","dual_drive","line_light","prompt_tone","charge_limit","speed_limit"}){
            ModelRegistry.Rule named=ModelRegistry.rule(f,ultra,null,null),plain=ModelRegistry.rule(f,ultraSibling,null,null);
            check(named.evidence==plain.evidence&&named.support==plain.support&&named.variant==plain.variant,"Naming the UT5 Ultra X changes no rule: "+f);
        }
        check(ModelRegistry.reported(ultra)&&ReportInvite.model(ultra).isEmpty()&&!ReportInvite.model(ultraSibling).isEmpty(),"The UT5 Ultra X is reported; its unreported siblings are still offered");
        check(ModelRegistry.driveModeLabelProduct(advertised("24182"))==25462&&ModelRegistry.driveModeLabelProduct(advertised("24181"))==0,
            "The GT3 Max's owner-reported codes (2 Drive, 3 Sport, 11 Walk) get names; its unreported sibling's stay raw");
        int ultraModes=ModelRegistry.driveModeLabelProduct(ultra);
        check(ultraModes==2538&&"WALK".equals(Telemetry.drivingModeLabel(ultraModes,11.0))&&"ECO".equals(Telemetry.drivingModeLabel(ultraModes,2.0))
            &&"SPORT".equals(Telemetry.drivingModeLabel(ultraModes,3.0))&&"5 (raw)".equals(Telemetry.drivingModeLabel(ultraModes,5.0)),
            "The UT5 Ultra X uses the UT5 MAX's drive-mode names (assumed until its owner reports): 11 Walk, 2 Eco, 3 Sport");
        check(ModelRegistry.driveModeLabelProduct(ultraSibling)==0&&!ModelRegistry.ut5Max(ultra)&&ModelRegistry.ratedWh(ultra)==null
            &&ModelRegistry.chargeReferenceProduct(ultra)==-1&&ModelRegistry.rangeFollowProduct(ultra)==0,
            "Only the names follow the UT5 MAX: its sibling stays raw, and no UT5 MAX charge, capacity or range assumption applies");
        check(ModelRegistry.ownerPhoto("UT5 Ultra X").equals("ut5ultrax"),"An owner's UT5 Ultra X answer gets its photo");
        // The XT5 Max (25292, group S): a tester's report (December 2026) makes it reported, and its tester answered the drive
        // modes (11 Walk, 2 Drive, 3 Sport): the GT5 Max's table, with 5 also Sport. Its sibling ID (25291) stays raw and unreported.
        DeviceDescriptor xt5Max=advertised("25292"),xt5MaxSibling=advertised("25291");
        check(ModelRegistry.reported(xt5Max)&&ReportInvite.model(xt5Max).isEmpty()&&!ModelRegistry.reported(xt5MaxSibling),"The XT5 Max is reported and no longer asked for a report; its sibling still is");
        int xt5MaxModes=ModelRegistry.driveModeLabelProduct(xt5Max);
        check(xt5MaxModes==25462&&"WALK".equals(Telemetry.drivingModeLabel(xt5MaxModes,11.0))&&"DRIVE".equals(Telemetry.drivingModeLabel(xt5MaxModes,2.0))
            &&"SPORT".equals(Telemetry.drivingModeLabel(xt5MaxModes,3.0))&&"SPORT".equals(Telemetry.drivingModeLabel(xt5MaxModes,5.0))
            &&"4 (raw)".equals(Telemetry.drivingModeLabel(xt5MaxModes,4.0)),"XT5 Max drive modes: 11 Walk, 2 Drive, 3 Sport (5 Sport too); others raw");
        check(ModelRegistry.driveModeLabelProduct(xt5MaxSibling)==0&&ModelRegistry.driveModeLabelProduct(xt5MaxSibling.withOwnerModel("XT5 Max"))==0
            &&!ModelRegistry.settingsByteIsAcceleration(xt5Max),"An XT5 Max sibling ID keeps raw codes; the XT5 Max has no acceleration byte for 5 to mean");
        // Its report verifies no control: every rule is its sibling's.
        for(ScooterCommands.Feature f:ScooterCommands.catalog()){
            ModelRegistry.Rule named=ModelRegistry.rule(f.key,xt5Max,null,null),plain=ModelRegistry.rule(f.key,xt5MaxSibling,null,null);
            check(named.evidence!=CapabilityResolver.Evidence.VOLT_VERIFIED&&named.evidence==plain.evidence&&named.support==plain.support&&named.variant==plain.variant,"The XT5 Max's report changes no ordinary rule: "+f.key);
        }
        // Unlock without phone's handlebar drawings, in the official app's order (eCross, ST5, UT5, NT3, 2781/2782 none, NT5 M/S, standard).
        ModelRegistry.Handlebar[] bars={ModelRegistry.Handlebar.UT5,ModelRegistry.Handlebar.UT5,ModelRegistry.Handlebar.UT5,ModelRegistry.Handlebar.UT5,
            ModelRegistry.Handlebar.ST5,ModelRegistry.Handlebar.ST5,ModelRegistry.Handlebar.ST5,ModelRegistry.Handlebar.ECROSS,ModelRegistry.Handlebar.ECROSS,
            ModelRegistry.Handlebar.NT3,ModelRegistry.Handlebar.NT5MS,ModelRegistry.Handlebar.STANDARD,ModelRegistry.Handlebar.STANDARD,null,null};
        DeviceDescriptor[] riders={serial("Q2538ZZ9US7777777"),ultra,advertised("25471"),DeviceDescriptor.of("Q2538ZZ9US7777777","25381",1,null,false,DeviceDescriptor.Transport.STANDARD,0),
            advertised("24411"),advertised("25171"),advertised("26201"),advertised("24431"),advertised("25291"),
            advertised("27451"),advertised("27991"),advertised("24182"),advertised("22131"),advertised("27811"),advertised("27821")};
        for(int i=0;i<riders.length;i++)check(ModelRegistry.unlockHandlebar(riders[i])==bars[i],"Unlock without phone draws "+bars[i]+" for "+riders[i]+", not "+ModelRegistry.unlockHandlebar(riders[i]));
        // The NT3 has a lever ahead of each grip, so its guide's spoken text says which one step 2 means (#541 review); one lever everywhere else.
        check(ModelRegistry.twoBrakeLevers(ModelRegistry.unlockHandlebar(advertised("27451")))&&ModelRegistry.twoBrakeLevers(ModelRegistry.unlockHandlebar(advertised("27011"))),"The NT3 names its left brake lever");
        for(ModelRegistry.Handlebar h:ModelRegistry.Handlebar.values())if(h!=ModelRegistry.Handlebar.NT3)check(!ModelRegistry.twoBrakeLevers(h),h+" has one brake lever in its guide");
        check(!ModelRegistry.twoBrakeLevers(null),"No drawing, no lever text");
        // An uncertain model gets no drawing: a Model ID mismatch (a GT3 Max serial advertising 2585, the UT5 MAX's serial advertising 24182), no ID, null.
        check(ModelRegistry.unlockHandlebar(DeviceDescriptor.of("Q2418ZZ9US7777777","25852",1,null,false,DeviceDescriptor.Transport.STANDARD,0))==null
            &&ModelRegistry.unlockHandlebar(DeviceDescriptor.of("Q2538ZZ9US7777777","24182",1,null,false,DeviceDescriptor.Transport.STANDARD,0))==null
            &&ModelRegistry.unlockHandlebar(DeviceDescriptor.of("","",0,null,false,DeviceDescriptor.Transport.STANDARD,0))==null
            &&ModelRegistry.unlockHandlebar(null)==null,
            "Unlock without phone draws nothing for an uncertain model: a Model ID mismatch, no model ID, or none");
        // A serial alone selects only the UT5 MAX (its own rule, as ut5Max): other families need the advertised Model ID.
        check(ModelRegistry.unlockHandlebar(serial("Q2538ZZ9US7777777"))==ModelRegistry.Handlebar.UT5&&ModelRegistry.ut5Max(serial("Q2538ZZ9US7777777"))
            &&ModelRegistry.unlockHandlebar(serial("Q2441ZZ9US7777777"))==null&&ModelRegistry.unlockHandlebar(serial("Q2443ZZ9US7777777"))==null
            &&ModelRegistry.unlockHandlebar(serial("Q2701ZZ9US7777777"))==null&&ModelRegistry.unlockHandlebar(serial("Q2799ZZ9US7777777"))==null
            &&ModelRegistry.unlockHandlebar(serial("Q2585ZZ9US7777777"))==null&&ModelRegistry.unlockHandlebar(serial("Q2418ZZ9US7777777"))==null,
            "A serial alone draws only the UT5 MAX's handlebar; every other family needs the advertised Model ID");
        // The XT5 Pro: named from an owner's report (24162, EU, group S), pictured from the model catalog (version 20); its full
        // drive-mode cycle matches the GT5 Max.
        DeviceDescriptor xt5=advertised("24162"),xt5Sibling=advertised("24161");
        check(ModelRegistry.modelName(xt5).equals("XT5 Pro")&&ModelRegistry.modelLine(xt5).equals("XT5 Pro")&&ModelRegistry.photo(xt5).equals("xt5pro")
            &&ModelRegistry.showsPhoto(xt5),"XT5 Pro name, line and catalog photo");
        check(ModelRegistry.reported(xt5)&&ReportInvite.model(xt5).isEmpty()&&!ReportInvite.model(xt5Sibling).isEmpty(),"The XT5 Pro is reported; its siblings are still offered");
        check(ModelRegistry.driveModeLabelProduct(xt5)==25462&&ModelRegistry.driveModeLabelProduct(xt5Sibling)==0,"XT5 Pro drive modes use the GT5 Max names; its sibling stays raw");
        check(ModelRegistry.modelName(xt5Sibling).isEmpty()&&ModelRegistry.ownerPhoto("XT5 Pro").equals("xt5pro"),"Another 2416 ID stays unnamed; an XT5 Pro answer shows its photo");
        for(String f:new String[]{"lock","maximum_speed","charge_limit","cruise_control","traction_control"}){
            ModelRegistry.Rule named=ModelRegistry.rule(f,xt5,null,null),plain=ModelRegistry.rule(f,xt5Sibling,null,null);
            check(named.evidence==plain.evidence&&named.support==plain.support&&named.variant==plain.variant,"Naming the XT5 Pro changes no rule: "+f);
        }
    }

    private static void gt3Report() {
        DeviceDescriptor gt3=both("Q2418ZZ9ES7777777","24182"),sibling=advertised("24181");
        check(ModelRegistry.modelName(gt3).equals("GT3 Max")&&ModelRegistry.photo(gt3).equals("gt3max")
            &&ModelRegistry.showsPhoto(gt3),"Owner-identified GT3 Max gets its existing photo");
        check(ModelRegistry.reported(gt3)&&ReportInvite.model(gt3).isEmpty(),"GT3 Max report is already received");
        check(ModelRegistry.ownerPhoto("GT3 Max").equals("gt3max"),"Manual GT3 Max photo still works");
        for(DeviceDescriptor unknown:new DeviceDescriptor[]{sibling,serial("Q2418ZZ9ES7777777"),
                both("Q2345ZZ9ES7777777","24182"),DeviceDescriptor.of("","24182",1,null,false,DeviceDescriptor.Transport.UNVERIFIED,0)})
            check(ModelRegistry.modelName(unknown).isEmpty()&&ModelRegistry.photo(unknown).isEmpty(),"Naming requires an exact, unconflicted standard advertised ID");
        java.util.List<ScooterCommands.Feature> features=new java.util.ArrayList<>(ScooterCommands.catalog());
        features.addAll(ScooterCommands.oemOnly());
        for(ScooterCommands.Feature feature:features) {
            String f=feature.key;
            ModelRegistry.Rule named=ModelRegistry.rule(f,gt3,null,null),plain=ModelRegistry.rule(f,sibling,null,null);
            check(named.evidence==plain.evidence&&named.support==plain.support&&named.variant==plain.variant,
                "Read-only GT3 report changes no control capability: "+f);
        }
        // A later report from an owner answered the modes (Drive 2, Sport 3, Walk 11): names only, no control rule changes above.
        check(ModelRegistry.driveModeLabelProduct(gt3)==25462,"GT3 Max drive modes are named from the owner's answer");
        // Settings byte 1 is the acceleration setting (Eco 3, Turbo 5), never the drive mode: the ACCELERATION prefixes,
        // groups D and O, and the GT3 Max (its owner's byte sat at Eco 3). The UT5 MAX and models without it keep the byte.
        for(String pid:new String[]{"23452","27141","25091","25462","25451","26191","24182"})
            check(ModelRegistry.settingsByteIsAcceleration(advertised(pid)),"Settings byte 1 is the acceleration setting: "+pid);
        for(String pid:new String[]{"22131","24162","24181","25471","24431"})
            check(!ModelRegistry.settingsByteIsAcceleration(advertised(pid)),"Settings byte 1 stays the drive mode: "+pid);
        check(!ModelRegistry.settingsByteIsAcceleration(serial("Q2538ZZ9US7777777"))&&!ModelRegistry.settingsByteIsAcceleration(null)
            &&!ModelRegistry.settingsByteIsAcceleration(advertised("")),"The UT5 MAX, no descriptor and no model ID keep the byte as the mode");
        // Version 18: the owner's recording showed the official app sending traction control; it is an ordinary OEM-mapped row (not verified).
        ModelRegistry.Rule tcs=ModelRegistry.rule("traction_control",gt3,null,null);
        check(tcs.support==CapabilityResolver.Support.KNOWN_ENCODING&&tcs.reason==CapabilityResolver.Reason.NONE&&tcs.evidence==CapabilityResolver.Evidence.OEM_MAPPED
            &&tcs.variant==ModelRegistry.OEM_TCS&&tcs.oemNote.isEmpty(),"The Spanish GT3 Max's traction control is the official row: "+tcs.evidence);
        // The same owner's log: maximum speed and kick-start 2 and 1 acknowledged, then read back unchanged. Version 17 follows the
        // official app's region rules instead: no Top speed in ES and kick-start 3–5 km/h, so neither needs an Unconfirmed label.
        ModelRegistry.Rule top=ModelRegistry.rule("maximum_speed",gt3,null,null),start=ModelRegistry.rule("start_speed",gt3,null,null);
        check(top.support==CapabilityResolver.Support.INCOMPATIBLE&&top.reason==CapabilityResolver.Reason.REGION_RULE,"The Spanish GT3 Max has no Top speed, as in the official app");
        check(start.variant==ModelRegistry.START_3_5&&!start.variant.allows(2)&&!start.variant.allows(1)&&start.variant.allows(3),"The Spanish GT3 Max's kick-start is 3–5 km/h, as in the official app");
        check(!ModelRegistry.unconfirmed(gt3,"maximum_speed")&&!ModelRegistry.unconfirmed(gt3,"start_speed")&&!ModelRegistry.unconfirmed(gt3,"headlight"),
            "Nothing is marked unconfirmed on the GT3 Max any more");
        // The mechanism stays: an entry marks only that control, only on that exact advertised model.
        ModelRegistry.NOT_KEPT.put("24182",new HashSet<>(java.util.Arrays.asList("start_speed")));
        try{
            check(ModelRegistry.unconfirmed(gt3,"start_speed")&&!ModelRegistry.unconfirmed(gt3,"headlight")&&!ModelRegistry.unconfirmed(gt3,null)
                &&!ModelRegistry.unconfirmed(sibling,"start_speed")&&!ModelRegistry.unconfirmed(serial("Q2418ZZ9ES7777777"),"start_speed")
                &&!ModelRegistry.unconfirmed(advertised("2538"),"start_speed"),"Unconfirmed applies to that control, only on the exact advertised model");
        }finally{ModelRegistry.NOT_KEPT.remove("24182");}
        check(ModelRegistry.NOT_KEPT.isEmpty(),"No model is listed as not keeping a change");
    }

    /** Photos bundled ahead of their Model ID: listed NAVEE models, shown on nothing yet, each ready to use once its ID is known. */
    private static void waitingPhotos() throws java.io.IOException {
        Set<String> keys=new HashSet<>();keys.add("ut5max");
        for(String[] known:ModelRegistry.knownModels().values()){if(!known[1].isEmpty())keys.add(known[1]);
            check(!ModelRegistry.WAITING_PHOTOS.containsKey(known[0])&&!ModelRegistry.WAITING_PHOTOS.containsValue(known[1]),"A model known by Model ID still waits: "+known[0]);}
        for(java.util.Map.Entry<String,String> w:ModelRegistry.WAITING_PHOTOS.entrySet()){
            check(w.getKey().equals(NaveeModels.exact(w.getKey())),"A waiting photo is not a listed NAVEE model: "+w.getKey());
            check(keys.add(w.getValue()),"Two models share the photo "+w.getValue());
        }
        check(!ModelRegistry.WAITING_PHOTOS.containsKey("GT5 Max")&&!ModelRegistry.WAITING_PHOTOS.containsKey("GT3 Max"),"GT5 Max and GT3 Max no longer wait for IDs");
        check(ModelRegistry.ownerPhoto("XT5 Ultra").equals("xt5ultra"),"An owner's XT5 Ultra answer shows its photo (known by Model ID since version 20)");
        // Listed names the catalog pictures under a series name show that photo.
        for(java.util.Map.Entry<String,String> m:ModelRegistry.SERIES_PHOTOS.entrySet()){
            check(m.getKey().equals(NaveeModels.exact(m.getKey()))&&keys.contains(m.getValue()),"A series photo is for a listed model and a known photo: "+m);
            check(ModelRegistry.ownerPhoto(m.getKey()).equals(m.getValue()),"An owner's answer shows the series photo: "+m.getKey());
        }
        // Each photo key is bundled and decodable by ScooterPhotos (a key may share another's file), so moving a model into KNOWN needs nothing else.
        java.util.List<String> photos=java.nio.file.Files.readAllLines(java.nio.file.Paths.get("src/com/jjricks/volt/ScooterPhotos.java"),java.nio.charset.StandardCharsets.UTF_8);
        for(String key:keys){
            String file=null;
            for(String line:photos){java.util.regex.Matcher m=java.util.regex.Pattern.compile("return R\\.drawable\\.(\\w+);").matcher(line);
                if(line.contains("case \""+key+"\":")&&m.find())file=m.group(1);}
            check(file!=null,"ScooterPhotos cannot show "+key);
            check(new java.io.File("res/drawable-nodpi/"+file+".webp").isFile(),"No bundled photo for "+key+" ("+file+")");
        }
        check(ModelRegistry.photo(advertised("23451")).isEmpty()&&ModelRegistry.modelName(advertised("23451")).isEmpty(),"An unknown Model ID gets no waiting photo");
    }
    /** The owner's "Which scooter is this?" answer names and pictures a scooter Volt can't identify, and changes nothing else. */
    private static void ownerAnswers() {
        DeviceDescriptor unknown=advertised("23451"),said=unknown.withOwnerModel("GT5 Max");
        check(ModelRegistry.modelName(said).equals("GT5 Max")&&ModelRegistry.photo(said).equals("gt5max")&&ModelRegistry.showsPhoto(said),"A listed answer names the scooter and shows that model's photo, known by another ID or still waiting");
        check(ModelRegistry.modelLine(said).equals(ModelRegistry.modelLine(unknown))&&ModelRegistry.modelLine(said).equals("Model 23451"),"The model line stays Volt's own (the Model ID)");
        check(ModelRegistry.resolve(said).layer==ModelRegistry.resolve(unknown).layer&&ModelRegistry.reported(said)==ModelRegistry.reported(unknown)
            &&ReportInvite.model(said).equals(ReportInvite.model(unknown)),"The answer changes no layer, report status or report offer");
        for(String f:new String[]{"lock","display_units","headlight","cruise_control","maximum_speed"}){
            ModelRegistry.Rule a=ModelRegistry.rule(f,said,null,null),b=ModelRegistry.rule(f,unknown,null,null);
            check(a.evidence==b.evidence&&a.support==b.support&&a.reason==b.reason&&a.preconditions.equals(b.preconditions)&&a.variant==b.variant,"The answer is no evidence for "+f);
        }
        check(ModelRegistry.photo(said.withFirmware(DeviceDescriptor.Firmware.NONE,false)).equals("gt5max")&&ModelRegistry.photo(said.withAdvertised("23451",5)).equals("gt5max"),"The answer survives firmware and advertised updates");
        check(ModelRegistry.photo(unknown.withOwnerModel("ST3 Pro")).equals("st3pro")&&ModelRegistry.photo(unknown.withOwnerModel("UT5 Max")).equals("ut5max")
            &&ModelRegistry.photo(unknown.withOwnerModel("N65i")).equals("n65i"),"A model Volt knows by another ID, or the UT5 MAX, uses its photo");
        check(ModelRegistry.modelName(unknown.withOwnerModel("N40")).equals("N40")&&ModelRegistry.photo(unknown.withOwnerModel("N40")).isEmpty(),"A listed model without a photo is named only");
        check(ModelRegistry.photo(unknown.withOwnerModel("GT3 Pro")).equals("gt3pro")&&ModelRegistry.photo(unknown.withOwnerModel("V40i")).equals("v40series"),
            "A listed answer the catalog pictures shows that photo, its own or its series'");
        check(ModelRegistry.modelName(advertised("22131").withOwnerModel("GT5 Max")).equals("N65i")&&ModelRegistry.photo(advertised("22131").withOwnerModel("GT5 Max")).equals("n65i")
            &&ModelRegistry.modelName(advertised("25381").withOwnerModel("GT3 Max")).equals("UT5 MAX"),"Volt's own identification always wins");
        for(String odd:new String[]{"Mystery GT9","gt5 max","GT5 Max ",""})
            check(ModelRegistry.modelName(unknown.withOwnerModel(odd)).isEmpty()&&ModelRegistry.photo(unknown.withOwnerModel(odd)).isEmpty(),"Only an exact listed name counts: '"+odd+"'");
        check(ModelRegistry.modelName(DeviceDescriptor.simulated("23451",0).withOwnerModel("GT5 Max")).isEmpty(),"The simulator ignores an answer");
        check(unknown.ownerModel.isEmpty()&&unknown.withOwnerModel(null).ownerModel.isEmpty()&&unknown.withOwnerModel("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx").ownerModel.isEmpty(),"No answer, a null or an oversized one is none");
    }

    /**
     * NAVEE's model catalog (the maintainer's copy, 17 November 2026): every scooter Model ID in it, with the name Volt shows.
     * Kids' K100 scooters are listed too (group M in the official app's rules); the Birdie golf carts are not scooters.
     */
    static final String[][] CATALOG={
        {"27452","NT3 Max"},{"25463","GT5 Max"},{"25093","N65i II"},{"26432","E60 Pro"},{"26202","UT3 Max"},{"26192","UT3 Pro"},{"26122","E60 Pro"},
        {"26232","V45i"},{"26342","E20 Lite"},{"26112","E45 Pro"},{"26142","S2"},{"25431","NT5 Max"},{"25852","UT5 Ultra X"},{"24492","NT5 Ultra X"},
        {"26582","NT5 Ultra"},{"25432","NT5 Max"},{"26572","NT5 Max+"},{"25732","E25 Go"},{"25472","UT5 Ultra"},{"25382","UT5 MAX"},{"25462","GT5 Max"},
        {"25452","GT5 Pro"},{"25172","ST5 Max"},{"25362","S2"},{"25092","N65i II"},{"25292","XT5 Max"},{"24432","XT5 Ultra"},{"25192","G5 Max"},
        {"25182","G5 Pro"},{"24422","G5"},{"24162","XT5 Pro"},{"25042","K100"},{"25052","K100 Pro"},{"25062","K100 Max"},{"24412","ST5 Pro"},
        {"24382","V50i Pro II"},{"24372","V40i Pro II"},{"24362","V25i Pro II"},{"23263","V3 Pro"},{"24222","EasyRide 25 Pro"},{"24172","EasyRide 20"},
        {"23452","ST3 Pro"},{"24012","ST3"},{"24182","GT3 Max"},{"24022","GT3"},{"24032","GT3 Pro"},{"23531","P50"},{"23262","V60i Pro"},
        {"23261","V60i Pro"},{"23342","S60"},{"23341","S60"},{"23222","S40"},{"23221","S40"},{"23272","V25 Pro Series"},{"23271","V25 Pro Series"},
        {"23282","V40 Series"},{"23281","V40 Series"},{"23292","V50i Pro"},{"23291","V50i Pro"},{"22131","N65i"},{"23141","V25 Series"},{"23142","V25 Series"}};
    /** Every catalog scooter is named and pictured by its exact Model ID; naming changes no rule and adds no report. */
    private static void catalog() {
        check(CATALOG.length==62,"62 catalog scooter IDs");
        Set<String> seen=new HashSet<>();
        for(String[] c:CATALOG){
            DeviceDescriptor d=advertised(c[0]);
            check(seen.add(c[0]),"Listed once: "+c[0]);
            check(ModelRegistry.modelName(d).equals(c[1])&&ModelRegistry.modelLine(d).equals(c[1]),"Catalog name for "+c[0]+": "+ModelRegistry.modelName(d));
            // The P50 is the one catalog scooter the catalog has no picture of.
            check(c[0].equals("23531")?!ModelRegistry.showsPhoto(d):ModelRegistry.showsPhoto(d),"Catalog photo for "+c[0]+": '"+ModelRegistry.photo(d)+"'");
            check(layer(d)==(c[0].equals("25382")?ModelRegistry.Layer.UT5_MAX:ModelRegistry.oemListed(c[0])?ModelRegistry.Layer.OEM_GROUP:ModelRegistry.Layer.SHARED),
                "Naming changes no layer: "+c[0]);
            // A serial that disagrees still drops the name and photo; a sibling ID (another fifth digit) gets neither.
            check(ModelRegistry.modelName(both("Q2213ZZ9US7777777",c[0])).isEmpty()||c[0].startsWith("2213"),"A conflicting serial is unnamed: "+c[0]);
            String sibling=c[0].substring(0,4)+"9";
            if(!c[0].equals("25382"))check(ModelRegistry.modelName(advertised(sibling)).isEmpty()&&!ModelRegistry.showsPhoto(advertised(sibling)),"An unlisted sibling ID stays unnamed: "+sibling);
        }
        // The UT5 MAX keeps its own photo; a different catalog picture never reaches the owner's scooter.
        check(ModelRegistry.photo(advertised("25382")).equals("ut5max")&&ModelRegistry.photo(advertised("25852")).equals("ut5ultrax"),"UT5 MAX and UT5 Ultra X keep their photos");
        // Several IDs of one model share its photo; the two S2 IDs have two pictures in the catalog.
        check(ModelRegistry.photo(advertised("25462")).equals(ModelRegistry.photo(advertised("25463")))&&ModelRegistry.photo(advertised("23141")).equals(ModelRegistry.photo(advertised("23142"))),
            "IDs of one model share a photo");
        check(!ModelRegistry.photo(advertised("25362")).equals(ModelRegistry.photo(advertised("26142"))),"The two S2 IDs keep their own pictures");
        // The UT5 Ultra (25472) keeps its own key but shows the UT5 Ultra X's photo file, not the catalog's NT3 Max image; no wire picture follows it.
        check(ModelRegistry.photo(advertised("25472")).equals("ut5ultra")&&ChargeWireModels.forKey("ut5ultra")==null&&ChargeFolded.forKey("ut5ultra")==null,"UT5 Ultra key");
        String shown;
        try{shown=new String(java.nio.file.Files.readAllBytes(java.nio.file.Paths.get("src/com/jjricks/volt/ScooterPhotos.java")),java.nio.charset.StandardCharsets.UTF_8);}
        catch(java.io.IOException e){throw new AssertionError(e);}
        check(shown.contains("case \"ut5ultrax\": case \"ut5ultra\": return R.drawable.ut5ultrax;"),"The UT5 Ultra shows the UT5 Ultra X photo");
        // Same-named models differ by ID (NT5 Max 25431 and 25432 have different controls): report drafts and the compatibility
        // screen show the named ID beside the name; Home and My scooters (modelName, modelLine) keep the name alone.
        check(ModelRegistry.modelLineWithId(advertised("25431")).equals("NT5 Max \u00b7 25431")&&ModelRegistry.modelLineWithId(advertised("25432")).equals("NT5 Max \u00b7 25432")
            &&ModelRegistry.modelName(advertised("25431")).equals("NT5 Max")&&ModelRegistry.modelLine(advertised("25432")).equals("NT5 Max"),"A named model's report line carries its ID");
        check(ModelRegistry.namedPid(advertised("22131")).equals("22131")&&ModelRegistry.modelLineWithId(advertised("22131")).equals("N65i \u00b7 22131"),"Known by an owner report: the ID too");
        check(ModelRegistry.modelLineWithId(serial("Q2538ZZ9US7777777")).equals("UT5 MAX")&&ModelRegistry.modelLineWithId(advertised("25381")).equals("UT5 MAX")
            &&ModelRegistry.modelLineWithId(advertised("24431")).equals("Model 24431")&&ModelRegistry.modelLineWithId(serial("Q2443ZZ9US7777777")).equals("Model 2443 (unconfirmed)")
            &&ModelRegistry.modelLineWithId(null).isEmpty()&&ModelRegistry.modelLineWithId(advertised("23451").withOwnerModel("GT5 Max")).equals("Model 23451")
            &&ModelRegistry.modelLineWithId(both("Q2213ZZ9US7777777","25431")).equals(ModelRegistry.modelLine(both("Q2213ZZ9US7777777","25431"))),
            "Lines that already name the ID, the UT5 MAX layer, an owner's answer and a conflicting serial are unchanged");
        // Golf carts stay an unsupported product, unnamed.
        for(String golf:new String[]{"24352","25152"})
            check(layer(advertised(golf))==ModelRegistry.Layer.UNSUPPORTED_PRODUCT&&ModelRegistry.modelName(advertised(golf)).isEmpty(),"A Birdie golf cart is not named: "+golf);
        // REPORTED stays the models with real owner reports.
        check(ModelRegistry.REPORTED.equals(new HashSet<>(java.util.Arrays.asList("22131","23452","24162","24182","25292","25462","25852"))),"REPORTED is the models with real reports (the XT5 Max joined in 2.0.8): "+ModelRegistry.REPORTED);
        // Naming verifies nothing: a newly named model's controls keep their evidence (no Volt-verified row, the shared lock),
        // its drive modes stay raw and it is still offered a compatibility report.
        Set<String> owners=new HashSet<>(java.util.Arrays.asList("22131","23452","24162","24182","25292","25462","25852","25382"));
        java.util.List<ScooterCommands.Feature> features=new java.util.ArrayList<>(ScooterCommands.catalog());
        features.addAll(ScooterCommands.oemOnly());
        for(String[] c:CATALOG){
            if(owners.contains(c[0]))continue;
            DeviceDescriptor d=advertised(c[0]);
            check(!ModelRegistry.reported(d)&&ReportInvite.model(d).equals(c[0]),"A newly named model is still offered a report: "+c[0]);
            check(ModelRegistry.driveModeLabelProduct(d)==0,"A newly named model's drive modes stay raw: "+c[0]);
            for(ScooterCommands.Feature f:features){
                ModelRegistry.Rule r=ModelRegistry.rule(f.key,d,null,null);
                check(r.evidence!=CapabilityResolver.Evidence.VOLT_VERIFIED&&!ModelRegistry.unconfirmed(d,f.key),"Naming verifies nothing: "+c[0]+" "+f.key);
            }
            check(ModelRegistry.rule("lock",d,null,null).evidence==CapabilityResolver.Evidence.SHARED_CONTRACT,"The shared lock keeps its evidence: "+c[0]);
        }
        // Every bundled model photo is one ScooterPhotos can show (nothing ships unused).
        String photos;
        try{photos=new String(java.nio.file.Files.readAllBytes(java.nio.file.Paths.get("src/com/jjricks/volt/ScooterPhotos.java")),java.nio.charset.StandardCharsets.UTF_8);}
        catch(java.io.IOException e){throw new AssertionError(e);}
        for(java.io.File f:new java.io.File("res/drawable-nodpi").listFiles()){
            String name=f.getName();if(!name.endsWith(".webp")||name.contains("_folded")||name.contains("_charge"))continue;
            check(photos.contains("return R.drawable."+name.replace(".webp","")+";"),"A bundled photo nothing shows: "+name);
        }
    }

    private static void assumptions() {
        DeviceDescriptor ut5=serial("Q2538ZZ9US7777777"),other=advertised("25471"),unknown=serial("Q2443ZZ9US7777777");
        check(ModelRegistry.ratedWh(ut5)==716.04&&ModelRegistry.ratedWh(other)==null&&ModelRegistry.ratedWh(unknown)==null,"Rated Wh is UT5 MAX only");
        check(ModelRegistry.showsPhoto(ut5)&&!ModelRegistry.showsPhoto(other)&&ModelRegistry.photo(ut5).equals("ut5max"),"Photo is UT5 MAX or a tester-checked model only");
        check(ModelRegistry.chargeReferenceProduct(ut5)==2538&&ModelRegistry.chargeReferenceProduct(other)==-1,"Charge reference is UT5 MAX only");
        check(ModelRegistry.driveModeLabelProduct(ut5)==2538&&ModelRegistry.driveModeLabelProduct(unknown)==0,"Drive-mode labels are UT5 MAX only");
        check(ModelRegistry.rangeFollowProduct(ut5)==2538&&ModelRegistry.rangeFollowProduct(other)==0,"Range follow is UT5 MAX only");
        check(ModelRegistry.modelName(ut5).equals("UT5 MAX")&&ModelRegistry.modelName(other).isEmpty(),"Model name");
        check(ModelRegistry.modelLine(ut5).equals("UT5 MAX")&&ModelRegistry.modelLine(advertised("24431")).equals("Model 24431")
            &&ModelRegistry.modelLine(unknown).equals("Model 2443 (unconfirmed)")&&ModelRegistry.modelLine(serial("")).isEmpty(),"Model line");
        check(ModelRegistry.ratedWh(both("Q2538ZZ9US7777777","24431"))==716.04,"A mismatched owner UT5 MAX keeps its assumptions");
    }

    private static void rules() {
        DeviceDescriptor us=serial("Q2538ZZ9US7777777"),de=serial("Q2538ZZ9DE7777777");
        for(ScooterCommands.Feature f:ScooterCommands.catalog()){
            ModelRegistry.Rule rule=ModelRegistry.rule(f.key,us,null,StatusFields.NONE);
            check(rule.support==CapabilityResolver.Support.KNOWN_ENCODING&&rule.variant!=null&&rule.variant.id.equals(f.key+".ut5"),"UT5 rule "+f.key);
            check((rule.evidence==CapabilityResolver.Evidence.VOLT_LAB)==f.experimental,"Lab evidence follows experimental "+f.key);
            check(rule.oemNote.isEmpty(),"US UT5 MAX carries no regional note "+f.key);
            check(ModelRegistry.variant(f.key,us,null,null)==rule.variant,"variant() is the rule's variant");
        }
        check(ModelRegistry.rule("cruise_control",us,null,null).evidence==CapabilityResolver.Evidence.VOLT_VERIFIED
            &&ModelRegistry.rule("pin",us,null,null).evidence==CapabilityResolver.Evidence.OEM_MAPPED
            &&ModelRegistry.rule("clock_sync",us,null,null).evidence==CapabilityResolver.Evidence.OEM_MAPPED,"Evidence levels");
        // Version 17: a UT5 MAX whose serial names a region outside the official app's USA bucket follows its Top speed
        // and kick-start rules; its other regional OEM rules stay notes, never restrictions.
        ModelRegistry.Rule max=ModelRegistry.rule("maximum_speed",de,null,null);
        check(max.support==CapabilityResolver.Support.INCOMPATIBLE&&max.reason==CapabilityResolver.Reason.REGION_RULE&&max.variant==null&&!max.oemNote.isEmpty(),
            "DE UT5 MAX has no Top speed, as in the official app");
        ModelRegistry.Rule start=ModelRegistry.rule("start_speed",de,null,null);
        check(start.support==CapabilityResolver.Support.KNOWN_ENCODING&&start.reason==CapabilityResolver.Reason.NONE&&start.variant.id.equals("start_speed.ut5_3_5")
            &&java.util.Arrays.equals(start.variant.values,new int[]{3,4,5})&&start.variant.decode==FeatureVariant.Decode.UT5_FEATURE
            &&start.evidence==CapabilityResolver.Evidence.VOLT_VERIFIED&&start.oemNote.isEmpty(),"DE UT5 MAX kick-start: the catalogue field, 3–5 km/h, no note");
        check(!ModelRegistry.rule("headlight",de,null,null).oemNote.isEmpty()&&!ModelRegistry.rule("line_light",de,null,null).oemNote.isEmpty()
            &&ModelRegistry.rule("display_units",de,null,null).oemNote.isEmpty()&&ModelRegistry.rule("cruise_control",de,null,null).support==CapabilityResolver.Support.KNOWN_ENCODING,
            "Other regional rules stay notes");
        for(String area:new String[]{"CN","RU"}){
            DeviceDescriptor bucket=serial("Q2538ZZ9"+area+"7777777");
            check(ModelRegistry.rule("maximum_speed",bucket,null,null).variant.id.equals("maximum_speed.ut5")&&ModelRegistry.rule("start_speed",bucket,null,null).variant.id.equals("start_speed.ut5")
                &&ModelRegistry.rule("start_speed",bucket,null,null).oemNote.isEmpty(),"A "+area+" UT5 MAX is in the official app's USA bucket");
        }
        DeviceDescriptor none=serial("Q2538ZZ9US777777");
        check(none.region==null&&ModelRegistry.rule("maximum_speed",none,null,null).support==CapabilityResolver.Support.KNOWN_ENCODING
            &&!ModelRegistry.rule("maximum_speed",none,null,null).oemNote.isEmpty()&&!ModelRegistry.rule("cruise_control",none,null,null).oemNote.isEmpty()
            &&ModelRegistry.rule("start_speed",none,null,null).variant.id.equals("start_speed.ut5")&&!ModelRegistry.rule("start_speed",none,null,null).oemNote.isEmpty()
            &&!ModelRegistry.rule("headlight",none,null,null).oemNote.isEmpty()&&ModelRegistry.rule("display_units",none,null,null).oemNote.isEmpty(),
            "No-region UT5 MAX keeps today's controls, with the OEM's strictest notes");
        DeviceDescriptor simNone=DeviceDescriptor.simulated("",0);
        check(simNone.region==null&&ModelRegistry.rule("maximum_speed",simNone,null,null).variant.id.equals("maximum_speed.ut5")
            &&ModelRegistry.rule("start_speed",simNone,null,null).variant.id.equals("start_speed.ut5"),"The default UT5 MAX simulator (no region) keeps Top speed and 0–5 km/h");
        // The UT5 MAX simulator takes a region (Developer options' UT5 MAX (US) and (EU)) and then decides as a real UT5 MAX of that region.
        for(String area:new String[]{"US","DE","FR","CN"}){
            DeviceDescriptor sim=DeviceDescriptor.simulated("",0,area),real=serial("Q2538ZZ9"+area+"7777777");
            for(String f:new String[]{"maximum_speed","start_speed","cruise_control","charge_limit"}){
                ModelRegistry.Rule s=ModelRegistry.rule(f,sim,null,null),r=ModelRegistry.rule(f,real,null,null);
                check(area.equals(sim.region)&&s.support==r.support&&s.reason==r.reason&&(s.variant==null?r.variant==null:r.variant!=null&&s.variant.id.equals(r.variant.id)),
                    "The UT5 MAX simulator in "+area+" decides "+f+" as a real "+area+" UT5 MAX: "+s.reason+" vs "+r.reason);
            }
        }
        check(ModelRegistry.rule("maximum_speed",DeviceDescriptor.simulated("",0,"DE"),null,null).reason==CapabilityResolver.Reason.REGION_RULE
            &&ModelRegistry.rule("start_speed",DeviceDescriptor.simulated("",0,"DE"),null,null).variant.id.equals("start_speed.ut5_3_5"),
            "A DE UT5 MAX simulator: no Top speed and 3–5 km/h, as the real one");
        check(ModelRegistry.rule("maximum_speed",serial("Q2538ZZ9us7777777"),null,null).reason==CapabilityResolver.Reason.REGION_RULE,
            "Lowercase us is not the OEM's USA bucket (its area is NA)");
        ModelRegistry.Rule lock=ModelRegistry.rule("lock",advertised("39991"),null,null);
        check(lock.support==CapabilityResolver.Support.KNOWN_ENCODING&&lock.evidence==CapabilityResolver.Evidence.SHARED_CONTRACT&&lock.variant==ModelRegistry.SHARED_LOCK,"Shared lock contract");
        check(ModelRegistry.rule("display_units",advertised("24431"),null,null).evidence==CapabilityResolver.Evidence.OEM_MAPPED
            &&ModelRegistry.rule("charge_limit",advertised("24431"),null,null).evidence==CapabilityResolver.Evidence.OEM_MAPPED
            &&ModelRegistry.rule("drive_speed_limit",advertised("24431"),null,null).reason==CapabilityResolver.Reason.MODEL_NOT_MAPPED,"OEM-mapped rows; the D-mode cap stays unmapped");
        check(ModelRegistry.VERSION==22,"Registry version records energy recovery Off as a try beside Low–High, the XT5 Max's ignored tries and drive-mode names, every catalog scooter named and pictured, the lower kick-start try outside the low-start region, traction control wherever the official app shows it and the official region rules for Top speed and kick-start, beside the experimental table (including not-mapped tries), the known N65i, ST3 Pro (with its owner-verified controls), GT5 Max, GT3 Max, UT5 Ultra X and XT5 Pro, the other regional unions and control tables");
        check(ModelRegistry.rule("display_units",both("Q2547ZZ9US7777777","25381"),null,null).reason==CapabilityResolver.Reason.IDENTITY_CONFLICT,"Conflict reason");
        // The Limited controls banner and its Identify pill (#965 F02): a model Volt can't tell yet, or an identity conflict
        // (its controls are hidden too, and before the fix it had neither banner nor Identify); never an identified model,
        // nor a UT5 MAX whose advertisement disagrees (its controls stay).
        DeviceDescriptor conflict=both("Q2547ZZ9US7777777","25381");
        check(ModelRegistry.resolve(conflict).conflict&&ModelRegistry.limitedBanner(conflict),"An identity conflict shows the banner with Identify");
        check(ModelRegistry.limitedBanner(both("Q2401ZZ9US7777777","24431")),"A listed advertised ID that conflicts with its serial shows the banner too");
        check(ModelRegistry.limitedBanner(serial("Q2547ZZ9US7777777"))&&ModelRegistry.limitedBanner(serial("")),"A model not identified yet shows the banner");
        DeviceDescriptor ut5Disagrees=both("Q2538ZZ9US7777777","25471");
        check(ModelRegistry.resolve(ut5Disagrees).conflict&&ModelRegistry.resolve(ut5Disagrees).layer==ModelRegistry.Layer.UT5_MAX&&!ModelRegistry.limitedBanner(ut5Disagrees),"A UT5 MAX an advertisement disagrees with keeps its controls: no banner");
        check(!ModelRegistry.limitedBanner(both("Q2547ZZ9US7777777","25471"))&&!ModelRegistry.limitedBanner(advertised("24431"))&&!ModelRegistry.limitedBanner(advertised("25292"))
            &&!ModelRegistry.limitedBanner(serial("Q2538ZZ9US7777777"))&&!ModelRegistry.limitedBanner(null),"An identified model (OEM-mapped, the UT5 MAX) has no banner");
        check(!ModelRegistry.limitedBanner(advertised("39991"))&&!ModelRegistry.limitedBanner(both("Q2401ZZ9US7777777","24011")),"An advertised model Volt doesn't list is identified: no banner (#965)");
        boolean unknownKey=false;try{ModelRegistry.rule("not_a_feature",us,null,null);}catch(IllegalArgumentException expected){unknownKey=true;}
        check(unknownKey,"Unknown keys are rejected");
    }

    private static void check(boolean condition,String message){assertions++;if(!condition)throw new AssertionError(message);}
}
