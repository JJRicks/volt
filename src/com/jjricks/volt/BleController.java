package com.jjricks.volt;

import android.Manifest;
import android.bluetooth.*;
import android.bluetooth.le.*;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.BroadcastReceiver;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.*;
import java.nio.charset.StandardCharsets;
import java.io.File;
import java.io.IOException;
import java.text.SimpleDateFormat;
import java.util.*;
import java.util.function.Consumer;

/** One serialized BLE session. Activity/fold changes never own or recreate the connection. */
public final class BleController {
    public interface Listener {void changed();}
    public enum State {DISCONNECTED,SCANNING,CONNECTING,AUTHENTICATING,READY,WAITING}
    public static final UUID SERVICE=UUID.fromString("0000d0ff-3c17-d293-8e48-14fe2e4da212"),WRITE=UUID.fromString("0000b002-0000-1000-8000-00805f9b34fb"),NOTIFY=UUID.fromString("0000b003-0000-1000-8000-00805f9b34fb"),CCCD=UUID.fromString("00002902-0000-1000-8000-00805f9b34fb");
    public final Telemetry telemetry=new Telemetry();
    private final Context context;private final ScooterProfiles profiles;private final Handler handler=new Handler(Looper.getMainLooper());private final BluetoothAdapter adapter;
    /** The status poll chain and the cadence the link has been on (StatusCadence.Chain): one pending poll per session at most. */
    private final StatusCadence.Chain cadence=new StatusCadence.Chain(new StatusCadence.Timer(){
        @Override public long now(){return BleController.now();}
        @Override public long awake(){return SystemClock.uptimeMillis();}
        @Override public void post(Runnable task,long delayMs){handler.postDelayed(task,delayMs);}
        @Override public void cancel(Runnable task){handler.removeCallbacks(task);}});
    private final Protocol.Decoder decoder=new Protocol.Decoder();private final ArrayDeque<byte[]> queue=new ArrayDeque<>();private final ArrayList<String> events=new ArrayList<>();
    /** Ownership is per queued frame, so stopping discovery never cancels ordinary polls or writes. */
    private final IdentityHashMap<byte[],DiscoveryCoordinator> discoveryQueue=new IdentityHashMap<>();
    /** The notice's background battery reads (sendQuietly), per queued frame: ReadPolicy never counts their silence. */
    private final Set<byte[]> quietReads=Collections.newSetFromMap(new IdentityHashMap<>());
    /** All transmitted 0x70 reads in this session, including those sent before a guided test exists. */
    private int outstandingStatusReads;
    private final LinkedHashMap<String,ScanResult> discoveries=new LinkedHashMap<>();private final LinkedHashMap<String,String> commandResults=new LinkedHashMap<>();
    private final HashMap<String,Long> resultTimes=new HashMap<>();private String resultsProfileId;
    /** Short connection states shared by the connection dialog, onboarding and the notification. */
    public static final String NEARBY_NEEDED="Nearby devices permission needed",BLUETOOTH_OFF="Bluetooth off",NO_PROFILE="No scooter set up",
            NOTHING_FOUND="No scooter found",OWNER_REJECTED="Owner identity rejected",LIMITED_MODEL="Limited controls on this model";
    private ScooterSimulation simulation;private boolean simulationChanging;private String simulationModel="",simulationRegion=null;
    /** Developer drive mode and charger: memory only, like the model; a new simulation starts Parked (its own default) in Sport. */
    private int simulationDriveMode=ScooterSimulation.SPORT;private boolean simulationFastCharger;
    /** Advertised model IDs seen in this scan, by MAC. One is committed to a profile only after authentication and a serial match on that MAC. */
    private final LinkedHashMap<String,AdvertisedIdentity.Result> advertised=new LinkedHashMap<>();
    private AdvertisedIdentity.Result pendingAdvertised;private String pendingAdvertisedMac="";private boolean identifying;
    /** Session 0x73 firmware for descriptor(); null = recompute from telemetry. */
    private DeviceDescriptor.Firmware sessionFirmware;
    /** bonded() is a Bluetooth service call; decisions reuse it for up to a second (setProximity re-checks the live bond). */
    private boolean bondCache;private long bondCheckedMs;
    /** Which reads this session sends (UT5 MAX: today's arrays). Reset on every connection. */
    private ReadPolicy readPolicy;
    /** Authentication handshake variant of this session, for the compatibility report; "" until authenticated. */
    private String authVariant="";
    /** The last compatibility check and its snapshot; never persisted. */
    private DiscoveryCoordinator discovery;private boolean discovering;private String discoveryProfileId;
    private DeviceDescriptor discoveryDescriptor;private StatusFields discoveryStatus;private List<CapabilityResolver.Decision> discoveryDecisions;private String discoveryAuth;
    /** Guided setting tests: the device-local journal (never backed up) and the live test, if any. */
    private final TestJournal testJournal;private GuidedTest test;private boolean testParked;private final HashSet<String> testFirmwareConfirmed=new HashSet<>();
    private final ConnectionEventLog diagnostics;private long intentionalDisconnectSequence;private boolean recoverableConnectionLoss;
    /** Control changes and their outcomes for report emails (CommandLog): typed, so it cannot hold an identity, a PIN or packet bytes. */
    private final CommandLog commands;private boolean commandSession,commandFirmware;
    /** Status values already flagged this session (once per control), and the last frame checked. */
    private final HashSet<String> flaggedStatus=new HashSet<>();private byte[] statusChecked;private long statusCheckedMs;
    private Listener listener;private BluetoothGatt gatt;private BluetoothGattCharacteristic writer;private BluetoothLeScanner scanner;private ScooterProfiles.Profile profile;
    private State state=State.DISCONNECTED;private CharSequence message=notConnected();private String serial="";private boolean invalidFrameNoted,checksumNoted;private boolean authenticated,wanted,scanning,writing,mtuRequested,discovered,subscribing,subscribed,challengePending,visible,recording;
    private long generationStartMs;private int generation,writeOperation,authRounds,retries,pollTicks,mtu=23;private long statusMs,lastFrameMs,motionMs,warningMs;
    /** Switched off but answering (ScooterPowerState, 2.0.5 item 5): this session's pushes, the latest one's time (now()), and the state last logged. */
    private final ScooterPowerState power=new ScooterPowerState();private long pushMs;private boolean offLogged;private int speedRaw=-1,driving=-1,warning;
    private Protocol.Frame statusFrame;private Mutation mutation;private ScooterCommands.PinState pinState;private long pinStateMs,mutationSequence,pinReadToken,pinReadSequence;private boolean pinReadPending;
    /** A PIN or proximity switch change waiting for Volt's own PIN read (one tap, PinReadHold). Never sent from here. */
    private final PinReadHold pinHold=new PinReadHold();
    /** Which of Volt's PIN reads each 0x7a answer belongs to: an answer to a read that already timed out is ignored (#964 review). */
    private final PinReadHold.Reads pinReads=new PinReadHold.Reads();
    /** How a held change's wait ended when the rider should hear it (a read that timed out or failed, a refusal), for Security to show once. */
    private CharSequence heldOutcome;
    /** Handshake responses stay private until the transport's hardware belongs to this profile. */
    private Protocol.Frame pendingStatusFrame,pendingSerialFrame;private long pendingStatusMs;
    /**
     * The phone's deep sleep total (cadence.slept()) when statusMs, lastFrameMs and pendingStatusMs were taken: the link is
     * judged on awake time (StatusCadence.Chain.linked/silent), so a sleep with a poll pending is never counted as silence.
     * ready(), statusAge() and reading freshness keep the elapsed age. Reset to the current total, never 0.
     */
    private long statusSleptMs=cadence.slept(),frameSleptMs=statusSleptMs,pendingStatusSleptMs=statusSleptMs;
    private long savedProfileMs,lastBatteryPollMs,scanSequence,backgroundDeadlineMs,batteryWatchUntilMs;private ScanCallback scanCallback;private Runnable scanTimeout;
    private static final class Mutation {String key;int cmd,target;long token,sentMs;boolean ack,sent;Long time,logTime;Integer logOffset;Integer lastRead;byte[] bytes;String dropResult;char[] desiredPin;MutationGate.Request request;FeatureVariant variant;Consumer<Boolean> completion;
        /** Until the frame goes out, the condition the caller accepted it under (holdUnsent); null for every other change. */
        LatchedCondition sendCondition;Runnable conditionClosed;
        /** Runs once when this change's frame is handed to Bluetooth (sent becomes true for good); null for none. */
        Runnable sentHook;
        /** When the app began this change (elapsed ms): a control's pending spinner counts from it (PendingControl). */
        long startedMs=now();
        Mutation(String k,int c,int v,long t){key=k;cmd=c;target=v;token=t;}}
    /** A proximity change whose link dropped before it was confirmed (ProximityFollowUp): checked on the reconnect's first status read. */
    private ProximityFollowUp.Recheck recheck;private long recheckSequence;
    /** The scooter this phone last asked to pair with, and one whose pairing ended without a bond while proximity read on. */
    private String bondAttemptMac="",pairingEndedMac="";
    /**
     * Find it nearby (FindNearby): the address of the attempt in progress, the timeouts at the saved address, the address
     * a confirmed find connects to (pendingFindMac until connect() closes the old link, then findMac for this link only;
     * "" otherwise), and the one-shot outcome the screens show (takeFindNotice).
     */
    private String attemptMac="",pendingFindMac="",findMac="";private final FindNearby.Timeouts timeouts=new FindNearby.Timeouts();private Msg findNotice;
    /**
     * The scan's latest signal per address (discoveries keeps each address's first result: its name and first-heard
     * place), and the manufacturer-data model IDs it heard (FindNearby.modelId), which the find sheet filters on.
     */
    private final LinkedHashMap<String,Integer> discoveryRssi=new LinkedHashMap<>();private final LinkedHashMap<String,AdvertisedIdentity.Result> advertisedModels=new LinkedHashMap<>();
    public BleController(Context c,ScooterProfiles p){context=c.getApplicationContext();profiles=p;diagnostics=ConnectionEventLog.open(new File(context.getNoBackupFilesDir(),"connection-events"));commands=CommandLog.open(new File(context.getNoBackupFilesDir(),"command-events"));testJournal=new TestJournal(TestJournal.file(new File(context.getNoBackupFilesDir(),"compat-tests")));BluetoothManager m=context.getSystemService(BluetoothManager.class);adapter=m==null?null:m.getAdapter();IntentFilter filter=new IntentFilter(BluetoothDevice.ACTION_BOND_STATE_CHANGED);filter.addAction(BluetoothAdapter.ACTION_STATE_CHANGED);if(Build.VERSION.SDK_INT>=33)context.registerReceiver(bluetoothReceiver,filter,Context.RECEIVER_EXPORTED);else context.registerReceiver(bluetoothReceiver,filter);}
    public void setListener(Listener l){listener=l;}
    /** Runtime only. The transition guard also prevents listeners from persisting display samples. */
    public boolean simulating(){return simulationChanging||simulation!=null;}
    public void setSimulation(boolean enabled){
        if(simulationChanging||enabled==(simulation!=null))return;
        simulationChanging=true;
        // Cancel pending real operations before any sample can be displayed. In-flight
        // callbacks also lose their generation/GATT identity when close() runs.
        // A sent release that simulation interrupts holds its scooter, as any other unconfirmed ending does.
        if(profile!=null)releaseHolds().ended(profile.id,releaseSent(mutation));
        wanted=false;recoverableConnectionLoss=false;handler.removeCallbacksAndMessages(null);endRecheck(ProximityFollowUp.Verdict.ABANDONED,null);clearMutation();
        close(State.DISCONNECTED);clearDiscovery();telemetry.clear();profile=null;scanner=null;discoveries.clear();advertised.clear();commandResults.clear();experimentBaselines.clear();
        simulationDriveMode=ScooterSimulation.SPORT;
        simulation=enabled?new ScooterSimulation():null;if(simulation!=null){simulation.setModel(simulationModel);applySimulationModel();}endCommandSession();
        state=enabled?State.READY:State.DISCONNECTED;
        if(enabled)updateSimulation();
        simulationChanging=false;
        notice(enabled?M.bleSimulationOn():M.bleSimulationOff());
    }
    /** Called by the visible UI's existing timer; no simulator background loop is created. */
    public void tickSimulation(){if(simulation==null||state!=State.READY)return;updateSimulation();}
    private void updateSimulation(){
        if(simulation==null)return;
        long time=Math.max(1,now());simulation.tick(telemetry,time);
        statusMs=lastFrameMs=motionMs=warningMs=time;statusSleptMs=frameSleptMs=cadence.slept();speedRaw=driving=warning=0;serial="SIMULATION";
    }
    public Map<String,Integer> simulationFeatures(){return simulation==null?Collections.emptyMap():simulation.features();}
    public boolean simulationCharging(){return simulation!=null&&simulation.charging();}
    public ScooterSimulation.Scene simulationScene(){return simulation==null?ScooterSimulation.Scene.PARKED:simulation.scene();}
    /** Parked, Riding or Charging at once: one tick rewrites every reading the scenes write (no half state). Memory only. */
    public void setSimulationScene(ScooterSimulation.Scene scene){if(simulation==null)return;boolean dropout=ScooterSimulation.DROPOUT.equals(simulation.script());simulation.setScene(scene);if(dropout)state=State.READY;tickSimulation();changed();}
    public int simulationDriveMode(){return simulationDriveMode;}
    /** A simulated chart point (ScooterSimulation.historyValue); the base itself when not simulating. Generated, never stored. */
    public double simulationHistoryValue(String key,double base,double fraction,double secondsBefore){return simulation==null?base:simulation.historyValue(key,base,fraction,secondsBefore);}
    /** The handlebar's drive mode, which no command sets: the simulator's reading only. */
    public void setSimulationDriveMode(int mode){if(simulation==null)return;simulation.setDriveMode(mode);simulationDriveMode=mode;tickSimulation();changed();}
    /** The charger the Charging scene uses (the owner's charger choice); only the UT5 MAX tells them apart. */
    public void setSimulationFastCharger(boolean fast){if(simulationFastCharger==fast)return;simulationFastCharger=fast;if(simulation!=null){simulation.setFastCharger(fast);tickSimulation();}}
    /** The charger the Automatic choice finds while simulating (ScooterSimulation.detectedFastCharger), or null. Nothing is saved. */
    public ChargeSessionStore.Charger simulationDetectedCharger(){Boolean fast=simulation==null?null:simulation.detectedFastCharger();return fast==null?null:fast?ChargeSessionStore.Charger.HIGH_SPEED:ChargeSessionStore.Charger.STOCK;}
    /**
     * The registry's facts for the simulated model and region (SimulatorModels.facts), handed to the simulation, and every
     * simulated setting brought to a value this model and region offer (ScooterSimulation.conform): a GT5 Max never opens
     * with the UT5 MAX's 50 km/h. Runs whenever the model or region changes, and when simulation starts.
     */
    private void applySimulationModel(){if(simulation==null)return;DeviceDescriptor d=descriptor();boolean[] f=SimulatorModels.facts(d);simulation.setModelFacts(f[0],f[1],f[2]);simulation.conform(d);simulation.setFastCharger(simulationFastCharger);
        // The model's own named drive-mode codes; a mode it doesn't name becomes its Sport.
        simulation.setDriveModes(SimulatorModels.driveModes(d));if(simulation.offersDriveMode(simulationDriveMode))simulation.setDriveMode(simulationDriveMode);else simulationDriveMode=simulation.driveMode();}
    /** The drive-mode codes the simulated model offers (SimulatorModels.driveModes); empty when not simulating. */
    public int[] simulationDriveModes(){return simulation==null?new int[0]:simulation.driveModes();}
    /**
     * The simulated model's name for headers and titles while simulating (SimulatorModels: "UT5 MAX", "GT5 Max", ...), else
     * null. Display only: the profile's own stored name never changes.
     */
    public String simulationName(){return simulating()?SimulatorModels.find(simulation==null?simulationModel:simulation.model(),simulationRegion).name:null;}
    /** Developer simulator model: "" (UT5 MAX) or a synthetic advertised ID. Memory only; never reaches a profile. */
    public String simulationModel(){return simulationModel;}
    /** Developer simulator serial region for the simulated model ("US", "DE", ... or null, the UT5 MAX's US default); memory only. */
    public String simulationRegion(){return simulationRegion;}
    /**
     * Like a model change, a region change that changes the simulated descriptor stops a running check and
     * clears its results (the report's descriptor would no longer match). The UT5 MAX simulator takes a region
     * too now (UT5 MAX (US) and (EU)), so it follows the same rule.
     */
    public void setSimulationRegion(String region){
        String next=region!=null&&region.matches("[A-Z]{2}")?region:null;
        if(simulation!=null&&!Objects.equals(DeviceDescriptor.simulated(simulation.model(),0,next).region,DeviceDescriptor.simulated(simulation.model(),0,simulationRegion).region)){if(discovering)stopDiscovery();clearDiscovery();}
        simulationRegion=next;applySimulationModel();tickSimulation();changed();
    }
    /** A picker entry's model and region together, so no listener sees the new region on the old model. */
    public void setSimulationModel(String pid,String region){
        String next=region!=null&&region.matches("[A-Z]{2}")?region:null,model=pid==null?"":pid;
        if(simulation!=null&&!Objects.equals(DeviceDescriptor.simulated(model,0,next).region,DeviceDescriptor.simulated(model,0,simulationRegion).region)&&model.equals(simulationModel)){if(discovering)stopDiscovery();clearDiscovery();}
        simulationRegion=next;setSimulationModel(model);
    }
    public void setSimulationModel(String pid){String next=pid==null?"":pid;if(simulation!=null&&!next.equals(simulationModel)){if(discovering)stopDiscovery();clearDiscovery();experimentBaselines.clear();telemetry.tally.clear();}if(!next.equals(simulationModel))endCommandSession();simulationModel=next;if(simulation!=null){simulation.setModel(simulationModel);applySimulationModel();tickSimulation();}changed();}
    /**
     * Riding-mode screenshot scripts (ScooterSimulation ids; "" for none). Memory only; no command exists.
     * The dropout script holds the link in Connecting, so readings go stale as on a real dropout.
     */
    public void setSimulationScript(String id){if(simulation==null)return;simulation.setScript(id);state=ScooterSimulation.DROPOUT.equals(simulation.script())?State.CONNECTING:State.READY;if(state==State.READY)updateSimulation();changed();}
    public void setSimulationCharging(boolean charging){if(simulation==null)return;simulation.setCharging(charging);tickSimulation();changed();}
    private void connectSimulation(){if(simulation==null)return;state=State.READY;updateSimulation();notice(M.bleSimulatedConnection());}
    /** Simulation changes need no caption or toast: the persistent banner already says the data is simulated. */
    private void quiet(){message="";changed();}
    private void simulationUnavailable(String action){notice(action+" is unavailable in simulation. No scooter command was sent.");}
    public State state(){return state;}public String message(){return ConnectionText.english(message);}public boolean ready(){if(simulating())return simulation!=null&&state==State.READY;return workAllowed()&&state==State.READY&&authenticated&&gatt!=null&&statusMs>0&&now()-statusMs<=7000&&!serial.isEmpty();}
    /**
     * The link is up and answering on the cadence it has actually been on (StatusCadence.linked with fastSinceMs): with
     * Volt open or recording, ready()'s answer once a status has arrived at the fast rate; for the first 7 s after a
     * switch from the background, a status from the 15 s poll still counts; out of sight, a status read up to the
     * background silence limit. Ages count awake time only (StatusCadence.Chain.linked): a phone asleep with a poll
     * pending has not had the chance to ask. For decisions that judge the link (the connect timeout, background facts, the
     * live charging card, charge alerts, the charge reference gate, a schedule change in flight), never for controls.
     */
    public boolean linked(){if(simulating())return ready();return linkUp();}
    private boolean linkUp(){return cadence.linked(workAllowed()&&state==State.READY&&authenticated&&gatt!=null&&!serial.isEmpty(),statusMs,statusSleptMs);}
    /** How old a reading with this own rule (TelemetryHistory.freshnessMs, say) may be on the cadence the link has been on (StatusCadence.readingFreshMs). */
    public long readingFreshMs(long baseMs){return simulating()?StatusCadence.readingFreshMs(baseMs,true):StatusCadence.readingFreshMs(baseMs,cadence.fast(),cadence.fastSinceMs(),now());}
    /**
     * This session's numeric reading of key while it is live by its own rule (TelemetryHistory.freshnessMs, through
     * readingFreshMs, on the elapsed clock), else null: for anything that shows the value as current. A reading from
     * before a sleep is not live, though the link may still be (linked()).
     */
    public Double liveNumber(String key){for(Telemetry.Metric m:telemetry.metrics())if(m.key.equals(key))return StatusCadence.live(m.updatedMs,now(),readingFreshMs(TelemetryHistory.freshnessMs(key)))?m.numericValue:null;return null;}
    public boolean connected(){return simulating()?simulation!=null&&state==State.READY:gatt!=null&&authenticated;}public Boolean locked(){Integer n=featureValue("lock");return ready()&&n!=null?(n!=0):null;}
    public String pending(){return mutation==null?null:mutation.key;}
    /** The PIN or proximity switch change waiting for its PIN read (PinReadHold): "pin", "proximity_key" or null. The Security page shows it as pending. */
    public String heldChange(){return pinHold.key();}
    /** The Security page closed (left, or built again): a change waiting for its PIN read is dropped, never sent. */
    public void securityLeft(){endHeld(PinReadHold.End.PAGE_LEFT);heldOutcome=null;openReadLink=-1;}
    /** The link Security's own PIN read went out on during this visit, or -1 (PinReadHold.readOnOpen). */
    private int openReadLink=-1;
    /**
     * Security is on screen: Volt's own PIN read, once per visit and link, so the switches are usable at once
     * (PinReadHold.readOnOpen). Read-only (0x7a) and quiet: no notice when it doesn't apply. True when a read was asked.
     */
    public boolean securityShown(){
        boolean real=!simulating(),owner=real&&profile!=null&&profile.role==0;
        CapabilityResolver.Decision read=owner?check(new MutationGate.Request(MutationGate.Kind.PIN_READ,PinReadHold.PIN,0,MutationGate.Origin.USER)):null;
        CapabilityResolver.Decision change=owner?check(new MutationGate.Request(MutationGate.Kind.PIN_ENABLE,PinReadHold.PIN,1,MutationGate.Origin.USER)):null;
        if(!PinReadHold.readOnOpen(!real,ready(),owner,read!=null&&read.available(),change!=null&&change.blockedByRide(),pinFresh(),pinReadPending,
                mutation!=null||pinHold.key()!=null,openReadLink==generation))return false;
        openReadLink=generation;send(ScooterCommands.readPin(true));return true;
    }
    /** Security left the screen: its next visit reads again. */
    public void securityHidden(){openReadLink=-1;}
    /**
     * Once: what ended the last held change's wait, when that happened after the tap (its read timed out or failed, or the
     * change it released was refused or already in place); null otherwise. Security shows it, as the tap shows its own (#964 review).
     */
    public CharSequence takeHeldOutcome(){CharSequence t=heldOutcome;heldOutcome=null;return t;}
    /** When the change in flight began (elapsed ms), else 0: a control's pending spinner counts from it (PendingControl). */
    public long pendingSinceMs(){return mutation==null?0:mutation.startedMs;}
    /**
     * The rider asked for the change in flight earlier than it began (a lock tap that waited for the scooter to take
     * writes): its pending spinner counts from then, from any control and after a rebuild. Never later than it began.
     */
    public void pendingSince(String key,long askedMs){if(mutation!=null&&mutation.key.equals(key)&&askedMs>0)mutation.startedMs=Math.min(mutation.startedMs,askedMs);}
    /** The value the write in flight asks for: a charge start's wire seconds, else its target; null with none. Report diagnostics only. */
    public Long pendingValue(){return mutation==null?null:mutation.time!=null?mutation.time:Long.valueOf(mutation.target);}
    /** A proximity change is waiting for the automatic reconnect to confirm it. */
    public boolean confirmingProximity(){return recheck!=null;}
    /** This phone's last pairing attempt with the connected scooter ended without a bond while proximity read on. */
    public boolean pairingEndedWithoutBond(){return gatt!=null&&!pairingEndedMac.isEmpty()&&pairingEndedMac.equals(gatt.getDevice().getAddress());}public int mtu(){return mtu;}public long statusAge(){return statusMs==0?Long.MAX_VALUE:now()-statusMs;}public long lastFrameAge(){return lastFrameMs==0?Long.MAX_VALUE:now()-lastFrameMs;}
    /** User disconnect is distinct from a transport loss, even while a retry is already pending. */
    public long intentionalDisconnectSequence(){return intentionalDisconnectSequence;}
    public boolean recoverableConnectionLoss(){return recoverableConnectionLoss;}
    /** Never returns the saved profile serial: recovery must verify this authenticated transport. */
    public String currentTransportSerial(){return !simulating()&&gatt!=null&&authenticated?serial:"";}
    public List<ConnectionEventLog.Record> diagnosticEvents(){return diagnostics.snapshot();}
    public boolean diagnosticEventsLoaded(){return diagnostics.loaded();}
    public boolean diagnosticStorageHealthy(){return diagnostics.storageHealthy();}
    List<CommandLog.Record> commandEvents(){return commands.snapshot();}
    boolean commandEventsLoaded(){return commands.loaded();}
    boolean commandStorageHealthy(){return commands.storageHealthy();}
    /**
     * Command log: a session header before this connection's first event (once more if its firmware arrives later),
     * then the event. Values pass CommandLog.loggable, so the PIN, times and the clock never carry one.
     */
    private void logCommand(CommandLog.Kind kind,MutationGate.Origin origin,String key,int value,CommandLog.Outcome outcome,int code,CapabilityResolver.Reason reason,Integer read,long elapsed){
        logCommand(kind,origin,key,value,outcome,code,reason,read,elapsed,null,null);
    }
    /** time and offset: what a charge start (wire start) or a clock sync (wall seconds) sent, with the UTC offset sent; else null. */
    private void logCommand(CommandLog.Kind kind,MutationGate.Origin origin,String key,int value,CommandLog.Outcome outcome,int code,CapabilityResolver.Reason reason,Integer read,long elapsed,Long time,Integer offset){
        try{noteSession();boolean timed=CommandLog.timed(key);commands.record(new CommandLog.Command(System.currentTimeMillis(),kind,origin,key,CommandLog.loggable(key,value),outcome,code,reason,
                read==null?null:CommandLog.loggable(key,read),elapsed,timed?time:null,timed?offset:null));}
        catch(IllegalArgumentException unloggable){/* a key outside the catalogue is never logged */}
    }
    private void logCommand(MutationGate.Request r,CommandLog.Outcome outcome,int code,CapabilityResolver.Reason reason,Integer read,long elapsed){
        logCommand(commandKind(r),r.origin,r.feature,r.value,outcome,code,reason,read,elapsed);
    }
    /** The pending mutation's own step; its value is the target it was admitted with. */
    private void logMutation(Mutation m,CommandLog.Outcome outcome,int code,Integer read){
        if(m.request==null)return;
        logCommand(commandKind(m.request),m.request.origin,m.key,m.target,outcome,code,null,read,m.sent?Math.max(0,now()-m.sentMs):-1,CommandLog.sentTime(m.sent,m.logTime),CommandLog.sentOffset(m.sent,m.logOffset));
    }
    private static CommandLog.Kind commandKind(MutationGate.Request r){
        return r.origin==MutationGate.Origin.GUIDED_TEST?CommandLog.Kind.TRY:r.origin==MutationGate.Origin.GUIDED_RESTORE?CommandLog.Kind.RESTORE
                :r.kind==MutationGate.Kind.PIN_READ?CommandLog.Kind.READ:CommandLog.Kind.SET;
    }
    private void noteSession(){
        DeviceDescriptor d=descriptor();boolean fw=d.firmwareThisSession;
        if(commandSession&&(commandFirmware||!fw))return;
        String model=!d.rulePid().isEmpty()?d.rulePid():d.family(),version=AppVersion.name(context);
        try{commands.record(new CommandLog.Session(System.currentTimeMillis(),CommandLog.journalVersion(version),model.matches("[0-9]{1,5}")?model:"",
                ModelRegistry.resolve(d).layer,firmware(fw?d.firmware.meter:null),firmware(fw?d.firmware.controller:null),simulating()));}
        catch(IllegalArgumentException unloggable){/* every field is sanitized above */}
        commandSession=true;commandFirmware=fw;
    }
    private static String firmware(String v){return v!=null&&v.matches("[0-9A-Za-z.]{1,16}")?v:"";}
    /** A new connection or simulator model starts a new command session. */
    private void endCommandSession(){commandSession=commandFirmware=false;flaggedStatus.clear();statusChecked=null;statusCheckedMs=0;}
    /** A guided write's journalled outcome; the wire's ACK and rejection and Volt's refusals are logged where they happen. */
    private void testOutcome(GuidedTest t,GuidedTest.Outcome o,int code,boolean inFlight,boolean restoring){
        long elapsed=mutation!=null&&mutation.sent&&guided(mutation)?Math.max(0,now()-mutation.sentMs):-1;
        try{CommandLog.Command c=CommandLog.fromTest(System.currentTimeMillis(),t,o,code,inFlight,restoring,elapsed);if(c!=null){noteSession();commands.record(c);}}
        catch(IllegalArgumentException unloggable){/* a key outside the catalogue is never logged */}
    }
    /**
     * Flags, once per control per session, a status value outside the model's domain for that control (a CHOICE such as
     * maximum_speed reading 0). Cheap: only a changed frame, at most every ten seconds; never the PIN or a time.
     */
    private void checkStatus(Protocol.Frame f){
        long now=now();if(statusChecked!=null&&(now-statusCheckedMs<10000||Arrays.equals(statusChecked,f.data)))return;
        statusChecked=f.data.clone();statusCheckedMs=now;
        DeviceDescriptor d=descriptor();ModelRegistry.Resolution r=ModelRegistry.resolve(d);StatusFields s=status();
        for(List<ScooterCommands.Feature> group:Arrays.asList(ScooterCommands.catalog(),ScooterCommands.oemOnly()))for(ScooterCommands.Feature feature:group){
            if(feature.sensitive||feature.type==ScooterCommands.Type.TIME||feature.type==ScooterCommands.Type.PIN||flaggedStatus.contains(feature.key))continue;
            try{
                FeatureVariant v=ModelRegistry.variant(feature.key,d,r,s);if(v==null)v=ModelRegistry.experimentalRule(feature.key,d,r,s).variant;
                Integer value=v==null||v.decode==FeatureVariant.Decode.BE32?null:v.read(s);
                if(value==null||v.allows(value)||value==v.sentinel||v.shows(value))continue;
                flaggedStatus.add(feature.key);
                logCommand(CommandLog.Kind.READ,null,feature.key,-1,CommandLog.Outcome.UNEXPECTED_VALUE,-1,null,value,-1);
            }catch(RuntimeException unreadable){/* a field this model does not decode is not a finding */}
        }
    }
    public void recordDiagnostic(ConnectionEventLog.Reason reason,int code){recordDiagnostic(reason,code,profile==null?null:profile.id);}
    /** journalProfile: the scooter this event belongs to (a connect attempt names the scooter before it becomes current). */
    private void recordDiagnostic(ConnectionEventLog.Reason reason,int code,String journalProfile){
        if(simulating())return;
        long elapsed=now();
        ConnectionEventLog.Record record=new ConnectionEventLog.Record(System.currentTimeMillis(),elapsed,reason,code,
                visible,recording,ConnectionEventLog.Phase.valueOf(state.name()),
                statusMs<=0?-1:Math.max(0,elapsed-statusMs),lastFrameMs<=0?-1:Math.max(0,elapsed-lastFrameMs));
        diagnostics.record(record);if(journalProfile!=null)journal.record(journalProfile,record);
    }
    /** Raw motion push facts for ride auto-end; -1/0 mean missing. All reset whenever the transport closes. */
    public long motionSampleMs(){return simulating()?0:motionMs;}public int speedRaw(){return simulating()?-1:speedRaw;}public int drivingStatus(){return simulating()?-1:driving;}
    public long lastFrameMs(){return simulating()?0:lastFrameMs;}public int connectionGeneration(){return generation;}public long connectionStartMs(){return generationStartMs;}
    public boolean stationary(){if(simulating())return simulation!=null&&state==State.READY;return motionMs>0&&now()>=motionMs&&now()-motionMs<6000&&speedRaw==0&&driving==0;}
    /**
     * Whether the scooter is switched off but still answering (ScooterPowerState's raw verdict): a ready link with fresh
     * status, no push for 10 s of awake time (10 s after connecting at first), on a scooter known to push; sticky until a
     * push, a charging reading included. Logic reads this: every change but the charging settings is refused, the charging
     * settings keep their waiver, and a recording ride's auto-end counts it as gone. The words read {@link #scooterOffShown}.
     */
    public boolean scooterOff(){return powerVerdict().off();}
    /**
     * Whether Volt says so: switched off, and not charging now (ScooterPowerState.shownOff). Home's "Scooter off", riding
     * mode's pill, the connection details and notification, and "Turn the scooter on first" (CapabilityResolver.Runtime
     * offWordsSuspended) follow this, so "Scooter off" never sits over the Charging view.
     */
    public boolean scooterOffShown(){ScooterPowerState.Result verdict=powerVerdict();return power.shownOff(verdict);}
    /** The verdict and why (diagnostics). */
    public ScooterPowerState.Result powerVerdict(){
        if(simulating())return power.verdict(awake(),true,ready(),false,false,false);
        return power.verdict(awake(),false,ready()&&statusFrame!=null,powerArmed(),status().fresh(now(),CapabilityResolver.STATUS_MAX_AGE_MS),
                ScooterPowerState.charging(telemetry.number("charging_state"),readingAge("charging_state"),telemetry.number("current_a"),readingAge("current_a")));
    }
    /** How old a reading is (now() time), -1 when it was never read. */
    private long readingAge(String key){for(Telemetry.Metric m:telemetry.metrics())if(m.key.equals(key))return m.updatedMs>0&&now()>=m.updatedMs?now()-m.updatedMs:-1;return -1;}
    /** Judged at all: the UT5 MAX layer, or a scooter that has pushed on an earlier connection. */
    private boolean powerArmed(){ScooterProfiles.Profile p=profile();return ScooterPowerState.armed(ModelRegistry.resolve(descriptor()).layer==ModelRegistry.Layer.UT5_MAX,p!=null&&p.pushesSeen);}
    /**
     * Up, but no push yet on this connection to a scooter that is judged (ScooterPowerState.awaitingPush): a ride's
     * auto-end keeps its countdown until the first push or the off verdict.
     */
    public boolean awaitingPush(){return !simulating()&&connected()&&power.awaitingPush(powerVerdict(),powerArmed());}
    /** Judged by ScooterPowerState: the UT5 MAX layer, or this scooter pushed before (never the simulator). */
    public boolean powerJudged(String profileId){ScooterProfiles.Profile p=profile();return !simulating()&&p!=null&&p.id.equals(profileId)&&powerArmed();}
    /** Automatic reconnects to the active scooter are paused after its ride ended with it switched off or gone (OffReconnectHold). */
    public boolean reconnectPaused(){ScooterProfiles.Profile p=profile();return p!=null&&offHold.held(p.id,visible);}
    /**
     * A ride on this scooter just ended automatically (stopReason, RideStore's token): when OffReconnectHold.pauses says so,
     * Volt stops reconnecting to it by itself. A waiting reconnect is dropped; a link that is still up stays.
     */
    public void rideEndedAutomatically(String profileId,String stopReason,boolean seenOff){
        if(!OffReconnectHold.pauses(stopReason,powerJudged(profileId),seenOff))return;
        offHold.hold(profileId);event("Ride ended with the scooter off or gone: reconnects paused until you connect or open Volt");
        // In sight the hold doesn't apply (OffReconnectHold.held): the retry loop carries on, and Volt leaving sight
        // applies it later (visibility). Out of sight it applies now.
        applyHold();
    }
    /**
     * A recorded hold that is active now (Volt out of sight), applied to the link as it stands (OffReconnectHold.drop):
     * an attempt that hasn't authenticated yet is closed, as Disconnect does before READY, and a waiting reconnect ends
     * in DISCONNECTED, so opening Volt auto-connects again. An authenticated link stays. Called when a ride end records
     * the hold, when Volt leaves sight, and when a posted retry finds the hold.
     */
    private void applyHold(){
        if(profile==null||!offHold.held(profile.id,visible))return;
        switch(OffReconnectHold.drop(gatt!=null,authenticated,state==State.WAITING)){
            case CLOSE_ATTEMPT:event("Reconnect attempt closed");close(State.DISCONNECTED);message=notConnected();changed();break;
            case STOP_WAITING:state=State.DISCONNECTED;message=notConnected();changed();break;
            default:break;
        }
    }
    /** The idle state's words, at start and when a paused reconnect is dropped. */
    private static CharSequence notConnected(){return M.bleStatusNotConnected();}
    /** The rider connects (connectLast, a scan pick) or the scooter pushed: automatic reconnects resume. */
    private void resumeReconnects(String profileId){if(offHold.release(profileId))event("Reconnects resume");}
    /** The latest push this connection (now() time), 0 for none: a ride's auto-end times a switch-off from it. */
    public long lastPushMs(){return simulating()?0:pushMs;}
    /** The diagnostics file's push_frames section. */
    public java.util.Map<String,Object> powerDiagnostics(){
        java.util.Map<String,Object> m=power.diagnostics(awake(),powerVerdict(),!simulating()&&powerArmed());m.put("simulated",simulating());return m;
    }
    /** A push arrived: remember that this scooter pushes, and say so if it had looked switched off. */
    private void pushed(){
        pushMs=now();
        ScooterProfiles.Profile p=profile;
        if(p!=null&&offHold.release(p.id))event("Scooter pushing again: reconnects resume");
        if(p!=null&&!p.pushesSeen){p.pushesSeen=true;profiles.update(p);}
        observePower(true);
    }
    /** Logs the switched-off verdict once, and a switch-on only when a push ends it (ScooterPowerState.logged); every poll and push looks. */
    private void observePower(){observePower(false);}
    /** pushedNow: from a push, which ends a logged off state as a switch-on whatever the verdict (ScooterPowerState.logged). */
    private void observePower(boolean pushedNow){
        ScooterPowerState.Logged logged=ScooterPowerState.logged(offLogged,powerVerdict(),pushedNow);
        if(logged==ScooterPowerState.Logged.NONE)return;
        offLogged=logged==ScooterPowerState.Logged.SWITCHED_OFF;
        if(logged==ScooterPowerState.Logged.SWITCHED_OFF)event("Scooter seems switched off: it answers, but no live data for 10 s");
        else if(logged==ScooterPowerState.Logged.SWITCHED_ON)event("Scooter switched on: live data again");
        changed();
    }
    public ScooterProfiles.Profile profile(){return profile==null?profiles.active():profile;}public List<ScanResult> discoveries(){return new ArrayList<>(discoveries.values());}public List<String> events(){return new ArrayList<>(events);}public Map<String,String> commandResults(){return new LinkedHashMap<>(commandResults);}
    /** Wall time of a key's latest result, or 0. */
    public long commandResultTime(String key){Long time=resultTimes.get(key);return time==null?0:time;}
    // ---- Display text (l10n batch B7) ------------------------------------------------------------
    // message(), the shared constants, the result tokens and the event log stay English ids; the screens show these.

    /** The connection state or last notice to show, in the current language (message() is its English id). */
    public CharSequence displayMessage(){return message;}
    /** displayMessage() as a String, for a toast; message() keeps the English for logs and comparisons. */
    public String displayText(){return message==null?null:message.toString();}
    /** A builder refusal as shown text: a ScooterCommands.Refused carries its Msg (english() is getMessage()); other developer errors stay as they are. */
    private static CharSequence refusal(Exception e){return e instanceof ScooterCommands.Refused?((ScooterCommands.Refused)e).msg():e.getMessage();}
    /** A control's latest result to show, or null; commandResults() keeps the English tokens. */
    public CharSequence displayResult(String key){
        String token=commandResults.get(key);if(token==null)return null;
        switch(ResultEvidence.of(token)){
            case CONFIRMED: return M.bleResultConfirmed();
            case SETTING_CONFIRMED: return M.bleResultSettingConfirmed();
            case CLOCK_ACCEPTED: return M.bleResultClockAccepted();
            case ACCEPTED_UNREADABLE: return M.bleResultAcceptedUnreadable();
            case NOT_CONFIRMED: return M.bleResultNotConfirmed();
            case CANCELLED: return M.bleResultCancelled();
            case GUIDED_TEST: return M.bleResultGuidedTest();
            case REJECTED:{int start=RESULT_REJECTED.length();Msg shown=M.bleResultRejected(Msg.verbatim(token.substring(start,Math.max(start,token.length()-1))));return shown.english().equals(token)?shown:token;}
            default: return token;
        }
    }
    /** What a control's latest result says, or null when it has none. */
    public ResultEvidence resultEvidence(String key){String token=commandResults.get(key);return token==null?null:ResultEvidence.of(token);}
    /**
     * The kind of a control's result. Each token is the English id stored in commandResults() (the RESULT_ constants):
     * MainActivity's chips compare it and ScooterService's diagnostics write it (reports stay English), so it never
     * follows the language. REJECTED's token is only the start: the scooter's error code and ")" follow it. OTHER is any
     * other producer's text (ProximityFollowUp's reconnect results, GuidedTest's outcomes), which displayResult shows as it is.
     * It matches exact tokens (and REJECTED's "Rejected (" start), so it is NOT a drop-in for MainActivity's chips, which
     * match by prefix: GuidedTest's "Rejected, code N" is OTHER here but "Rejected" there. A caller that switches a chip
     * to this enum must keep those prefix rules for OTHER tokens.
     */
    public enum ResultEvidence{
        CONFIRMED(RESULT_CONFIRMED),SETTING_CONFIRMED(RESULT_SETTING_CONFIRMED),CLOCK_ACCEPTED(RESULT_CLOCK_ACCEPTED),ACCEPTED_UNREADABLE(RESULT_ACCEPTED_UNREADABLE),
        NOT_CONFIRMED(RESULT_NOT_CONFIRMED),REJECTED(RESULT_REJECTED),CANCELLED(RESULT_CANCELLED),GUIDED_TEST(RESULT_GUIDED_TEST),OTHER(null);
        /** The English id (REJECTED: its start; OTHER: none). */
        public final String token;
        ResultEvidence(String token){this.token=token;}
        /** The kind of a stored token; never null. */
        public static ResultEvidence of(String token){
            if(token==null)return OTHER;
            for(ResultEvidence e:values())if(e.token!=null&&e!=REJECTED&&e.token.equals(token))return e;
            return token.startsWith(RESULT_REJECTED)?REJECTED:OTHER;
        }
    }
    /** The reason of the failed(Msg, ...) call in progress: its drop notice is shown as the catalog template that prints it. */
    private Msg dropReason;
    /** failed(String, ...) with the reason as a catalog message; the drop rules and the event log still get its English. */
    private void failed(Msg why,boolean retry,ConnectionEventLog.Reason reason,int code){
        Msg outer=dropReason;dropReason=why;
        try{failed(why.english(),retry,reason,code);}finally{dropReason=outer;}
    }
    public ScooterCommands.PinState pinState(){return pinState;}
    /** Model rules for this scooter (simulated model while simulating). */
    public ModelRegistry.Resolution resolution(){return ModelRegistry.resolve(descriptor());}
    /**
     * The scooter pages' "Limited controls on this model" banner, with its Identify pill: a ready link to a model Volt can't
     * identify yet (modelUnidentified) or whose advertised Model ID conflicts with its serial (ModelRegistry.limitedBanner).
     * An identified model never shows it (owner, Dec 7 2026), whatever Volt maps for it; it once showed for every model
     * outside the UT5 MAX layer.
     */
    public boolean limitedBanner(){return ready()&&ModelRegistry.limitedBanner(descriptor());}
    /** The scooter pages' "Limited features on EU models" note before its per-scooter dismissal (EuModelsNote, ModelRegistry.regionLimitedBanner). */
    public boolean regionLimitedBanner(){return ready()&&ModelRegistry.regionLimitedBanner(descriptor());}
    /** No advertised model ID yet (and no conflict): Identify can capture it. */
    public boolean modelUnidentified(){DeviceDescriptor d=descriptor();ModelRegistry.Resolution r=ModelRegistry.resolve(d);return r.layer==ModelRegistry.Layer.SHARED&&!r.conflict&&d.pidSource()!=DeviceDescriptor.PidSource.ADVERTISED;}
    /**
     * Whether the UI shows this control for the scooter's model: a known encoding, or no identity
     * evidence yet (a profile that has never connected). Availability is still decision(key).
     */
    public boolean controlOffered(String key){
        CapabilityResolver.Decision d=decision(key);
        // A profile without identity evidence shows UT5 MAX catalogue rows (unavailable); controls only other models have wait for a mapping.
        return d.support==CapabilityResolver.Support.KNOWN_ENCODING||!simulating()&&descriptor().pidSource()==DeviceDescriptor.PidSource.NONE&&!ScooterCommands.oemOnly(key);
    }
    /** The decision the UI shows for a control; the same resolver admits every write. */
    public CapabilityResolver.Decision decision(String key){return duringDiscovery(CapabilityResolver.decide(key,descriptor(),status(),runtime(key)));}
    /** Experimental controls: whether this control may be tried now (ModelRegistry.experimentalRule; only Lab variants). */
    public CapabilityResolver.Decision experimentalDecision(String key){return duringDiscovery(CapabilityResolver.decideExperimental(key,descriptor(),status(),runtime(key)));}
    /** Help verify: whether this guided-test control (offered by the official app, not verified by Volt) may be tried now. */
    public CapabilityResolver.Decision verifyDecision(String key){return duringDiscovery(CapabilityResolver.decideVerify(key,descriptor(),status(),runtime(key)));}
    /** Either group's try decision (CapabilityResolver.decideTry). */
    public CapabilityResolver.Decision tryDecision(String key){return duringDiscovery(CapabilityResolver.decideTry(key,descriptor(),status(),runtime(key)));}
    /**
     * A try from Experimental controls. On a scooter it is a journalled guided write (startTry): baseline, journal,
     * write, readback, the owner's answer, then the value stays until Set back. The simulator changes its memory.
     */
    public boolean setExperimental(String key,int value){return simulating()?set(key,value,MutationGate.Origin.EXPERIMENTAL):startTry(key,value);}
    /**
     * The value Set back returns to, or null: a kept try's value before it, while today's try rule still offers it under
     * the same variant (GuidedTest.setBackValue); the simulator: its first change this session.
     */
    public Integer experimentBaseline(String key){
        if(simulating())return experimentBaselines.get(key);
        ScooterProfiles.Profile p=profile();TestJournal.Entry e=p==null?null:testJournal.latestTry(p.id,key);
        return e==null?null:GuidedTest.setBackValue(e,tryDecision(key).variant);
    }
    /** The latest try of this control on the active scooter (journalled, so it survives restarts), or null. */
    public TestJournal.Entry latestTry(String key){ScooterProfiles.Profile p=profile();return p==null?null:testJournal.latestTry(p.id,key);}
    /** Whether this control was tried on the active scooter before its last try was pruned (TestJournal.triedBefore). */
    /** Home's find that waited (MainActivity.resumePendingScan) still opens, for the profile it was tapped for: FindNearby.homeFindStillWanted. */
    public boolean homeFindStillWanted(String tappedFor){
        ScooterProfiles.Profile p=profiles.active();
        return p!=null&&FindNearby.homeFindStillWanted(tappedFor,p.id,p.mac,p.serial,connected()||answeringAt(p.mac),simulating(),recording,mutation!=null);
    }
    public boolean triedBefore(String key){ScooterProfiles.Profile p=profile();return p!=null&&testJournal.triedBefore(p.id,key);}
    /** The simulator's Set back values, per control, for this session only. */
    private final LinkedHashMap<String,Integer> experimentBaselines=new LinkedHashMap<>();
    /** Value-specific decision (lock direction): unlock follows the recovery contract. */
    public CapabilityResolver.Decision decision(String key,int value){return duringDiscovery(CapabilityResolver.admit(key,value,descriptor(),status(),runtime(key)));}
    /** The decision this change would get once the write in flight finishes: riding, warnings and the rest still refuse. Read-only. */
    public CapabilityResolver.Decision decisionOnceIdle(String key,int value){CapabilityResolver.Runtime rt=runtime(key);rt.busy=false;return duringDiscovery(CapabilityResolver.admit(key,value,descriptor(),status(),rt));}
    private StatusFields status(){return StatusFields.of(statusFrame,statusMs);}
    /** A lock change stops a running compatibility check first, so only other features see it as active. */
    private CapabilityResolver.Runtime runtime(String feature){
        CapabilityResolver.Runtime rt=new CapabilityResolver.Runtime();long now=now();ScooterProfiles.Profile p=profile();
        rt.discovery=discovering&&!"lock".equals(feature);
        // A guided test holds every other change; locking stays a normal decision (a pending test write still makes it wait).
        rt.test=testing()&&!"lock".equals(feature);rt.testFeature=test==null?"":test.feature;rt.recording=recording;rt.parkedConfirmed=testParked;rt.testTry=test!=null&&test.keeps();
        rt.simulation=simulating();rt.ready=ready();rt.busy=mutation!=null;rt.scooterOff=scooterOff();rt.offWordsSuspended=rt.scooterOff&&!scooterOffShown();rt.stationary=stationary();rt.motionSeen=rt.simulation||motionMs>0;
        rt.warningActive=warning!=0&&now-warningMs<6000;rt.owner=p!=null&&p.role==0;
        if(bondCheckedMs==0||now-bondCheckedMs>1000){bondCache=bonded();bondCheckedMs=now;}rt.bonded=bondCache;
        rt.pinEnabledFresh=pinFresh()&&pinState!=null&&pinState.status==0&&pinState.configured&&Boolean.TRUE.equals(pinState.enabled);
        rt.nowMs=now;return rt;
    }
    /** The simulator's decisions skip runtime checks; a running check still holds its writes. */
    private CapabilityResolver.Decision duringDiscovery(CapabilityResolver.Decision d){
        return discovering&&simulating()&&d.available()&&!d.feature.equals("lock")?CapabilityResolver.withReason(d,CapabilityResolver.Reason.DISCOVERY_ACTIVE):d;
    }
    private boolean pinFresh(){return pinStateMs!=0&&now()-pinStateMs<=10000;}
    /**
     * Read-only model evidence for this connection: the profile's saved identity plus the 0x73
     * firmware read in this session (telemetry is cleared on every connect). GATT is verified before
     * authentication, so the transport is standard. Every control decision starts here.
     */
    public DeviceDescriptor descriptor(){
        if(simulating())return DeviceDescriptor.simulated(simulation==null?simulationModel:simulation.model(),0,simulationRegion);
        ScooterProfiles.Profile p=profile();DeviceDescriptor.Firmware fw=sessionFirmware;
        if(fw==null){
            String[] keys={"meter_version","controller_version","battery_version","screen_version","uwb_version"},values=new String[5];long seen=-1;
            for(Telemetry.Metric m:telemetry.metrics())for(int i=0;i<keys.length;i++)if(m.sourceCmd==0x73&&m.key.equals(keys[i])){values[i]=m.value;seen=Math.max(seen,m.updatedMs);}
            fw=sessionFirmware=DeviceDescriptor.Firmware.fromTelemetry(values[0],values[1],values[2],values[3],values[4],seen);
        }
        if(p==null)return DeviceDescriptor.of("","",0,fw,false,DeviceDescriptor.Transport.STANDARD,0);
        return p.descriptor(fw,connected()&&fw.any(),DeviceDescriptor.Transport.STANDARD);
    }
    /** Live value from this session's status. Another model's variant (or its experimental one) decodes its own field (the UT5 MAX keeps the catalogue decoder). */
    public Integer featureValue(String key){if(simulating())return simulation==null?null:simulation.featureValue(key);try{ScooterCommands.Feature f=ScooterCommands.find(key);DeviceDescriptor d=descriptor();StatusFields s=status();FeatureVariant v=f.sensitive?null:ModelRegistry.variant(key,d,null,s);if(v==null&&!f.sensitive)v=ModelRegistry.experimentalRule(key,d,null,s).variant;if(v!=null&&v.decode!=FeatureVariant.Decode.UT5_FEATURE&&v.readable)return v.read(status());return f.readback(statusFrame);}catch(Exception e){return null;}}
    /** Values this model offers now (UT5 MAX: today's catalogue choices); empty when not mapped. */
    public int[] featureChoices(String key){try{return decision(key).values();}catch(Exception e){return new int[0];}}
    public boolean permissions(){return Build.VERSION.SDK_INT>=31?context.checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN)==PackageManager.PERMISSION_GRANTED&&context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT)==PackageManager.PERMISSION_GRANTED:context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION)==PackageManager.PERMISSION_GRANTED;}
    public boolean bluetoothEnabled(){try{return adapter!=null&&permissions()&&adapter.isEnabled();}catch(SecurityException denied){return false;}}
    public boolean bonded(){return !simulating()&&permissions()&&gatt!=null&&gatt.getDevice().getBondState()==BluetoothDevice.BOND_BONDED;}
    public void bond(){if(simulating()){simulationUnavailable("Bluetooth pairing");return;}if(!gate(new MutationGate.Request(MutationGate.Kind.BOND,"proximity_key",1,MutationGate.Origin.USER)))return;if(pinStateMs==0||now()-pinStateMs>10000){readPin();notice(M.blePairReadPin());return;}if(pinState==null||pinState.status!=0||!pinState.configured||!Boolean.TRUE.equals(pinState.enabled)){notice(M.blePairNeedsPin());return;}if(bonded()){notice(M.blePairAlready());return;}try{if(gatt.getDevice().createBond()){bondAttemptMac=gatt.getDevice().getAddress();pairingEndedMac="";notice(M.blePairApprove());}else notice(M.blePairNotStarted());}catch(Exception e){notice(M.blePairUnavailable());}}
    private final BroadcastReceiver bluetoothReceiver=new BroadcastReceiver(){@Override public void onReceive(Context c,Intent intent){if(simulating())return;if(BluetoothAdapter.ACTION_STATE_CHANGED.equals(intent.getAction())){int value=intent.getIntExtra(BluetoothAdapter.EXTRA_STATE,-1);if(value==BluetoothAdapter.STATE_OFF){if(gatt!=null||wanted||state==State.WAITING)failed(BLUETOOTH_OFF,false,ConnectionEventLog.Reason.ADAPTER_OFF,value);else recordDiagnostic(ConnectionEventLog.Reason.ADAPTER_OFF,value);}else if(value==BluetoothAdapter.STATE_ON&&wanted&&gatt==null&&workAllowed()&&!reconnectPaused())connectLast();return;}BluetoothDevice device=intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE);if(device==null)return;String mac=device.getAddress();
            boolean ours=gatt!=null&&mac.equals(gatt.getDevice().getAddress()),attempted=mac.equals(bondAttemptMac);if(!ours&&!attempted)return;
            int value=intent.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE,-1);bondCheckedMs=0;Integer near=ours?featureValue(ProximityFollowUp.KEY):null;
            if(value==BluetoothDevice.BOND_BONDED){bondAttemptMac=pairingEndedMac="";notice(ProximityFollowUp.pairedNotice(near));}
            // A pairing that ends without a bond while proximity reads on is only reported: the official app sends 0x61 00 here, Volt never writes by itself.
            else if(value==BluetoothDevice.BOND_NONE){if(attempted){bondAttemptMac="";pairingEndedMac=near!=null&&near==1?mac:"";}notice(ProximityFollowUp.pairingEndedNotice(attempted,near));}}};
    private boolean workAllowed(){if(simulating())return false;return visible||recording||batteryWatch()||context.getSharedPreferences("app_settings",Context.MODE_PRIVATE).getBoolean("background_connection",false)||backgroundDeadlineMs>now();}
    /**
     * Charge alerts' bounded background hold (ScooterService): keeps the link and reads the battery as an open
     * screen does, at the background pace, without counting as a recording (which would stop a compatibility
     * check and hold guided tests). Set before visibility(); 0 ends it.
     */
    public void watchBattery(long untilMono){batteryWatchUntilMs=simulating()?0:Math.max(0,untilMono);}
    private boolean batteryWatch(){return batteryWatchUntilMs>now();}
    public void visibility(boolean v,boolean r){visibility(v,r,0);}
    /**
     * The cadence follows visible||recording at once (StatusCadence.Chain): after the resume refresh is queued, the pending
     * poll moves to the new cadence, one period after the last status request, so no slow timer outlives a return.
     * Moving the poll also moves its silence check, so a switch checks silence itself first: requests and switches alone
     * (Volt in and out of sight) never keep a link that stopped answering, past the limits in awake time.
     */
    public void visibility(boolean v,boolean r,long deadline){if(simulating()){visible=v;recording=false;backgroundDeadlineMs=0;cadence.cadence(v);if(v)tickSimulation();return;}boolean resumed=v&&!visible,left=!v&&visible,started=r&&!recording;if(resumed&&offHold.releaseAll())event("Volt opened: reconnects resume");visible=v;recording=r;backgroundDeadlineMs=deadline;if(left)applyHold();if(left)endHeld(PinReadHold.End.PAGE_LEFT);boolean switched=cadence.cadence(v||r);if(started&&discovering)stopDiscovery();if(!workAllowed())suspend();else if(switched&&authenticated&&gatt!=null&&lostToSilence())return;else if(resumed&&authenticated)refresh(false);if(switched)cadence.retime();}
    /**
     * Connects to the active scooter. Every automatic caller checks reconnectPaused() first (OffReconnectHold), so a call
     * that gets here is the rider's own (or a recording's) and ends that pause.
     */
    public void connectLast(){if(simulating()){connectSimulation();return;}if(!workAllowed()){suspend();return;}ScooterProfiles.Profile p=profiles.active();if(p==null||!p.configured()){notice(NO_PROFILE);return;}if(heldBack(p))return;resumeReconnects(p.id);if(gatt!=null&&(state==State.CONNECTING||state==State.AUTHENTICATING||connected())&&profile!=null&&p.id.equals(profile.id))return;wanted=true;retries=0;identifying=false;if(p.mac.isEmpty())scan();else connect(p,p.mac);}
    public void connectDiscovered(ScanResult result){if(simulating()){connectSimulation();return;}if(!workAllowed()){suspend();return;}ScooterProfiles.Profile p=profiles.active();if(p==null||!p.configured()){notice(NO_PROFILE);return;}
        if(heldBack(p))return;
        // Never a saved scooter's owner key to another address without a confirmed find (FindNearby.mayConnect): the
        // ordinary scan sheet routes such a pick through find mode, and this refuses anything else.
        if(!FindNearby.mayConnect(p.mac,result.getDevice().getAddress(),pendingFindMac))return;
        resumeReconnects(p.id);wanted=true;retries=0;
        // Remember this device's advertised model ID; remember() commits it only after authentication and a serial match.
        String mac=result.getDevice().getAddress();AdvertisedIdentity.Result id=advertised.get(mac);if(id==null&&result.getScanRecord()!=null)id=AdvertisedIdentity.parse(result.getScanRecord().getBytes());
        pendingAdvertised=id;pendingAdvertisedMac=id==null?"":mac;connect(p,mac);}
    /**
     * Captures the advertised model ID: an intentional disconnect, a scan for the saved scooter
     * only (8 s), then the normal authenticated connection. Sends no scooter command.
     */
    public void identifyModel(){
        if(simulating()){simulationUnavailable("Identify model");return;}
        if(recording){notice(M.bleStopRecordingFirst());return;}
        if(mutation!=null){notice(M.bleWaitCurrentChange());return;}
        if(discovering){notice(M.bleStopCheckFirst());return;}
        ScooterProfiles.Profile p=profiles.active();if(p==null||!p.configured()){notice(NO_PROFILE);return;}if(p.mac.isEmpty()){notice(M.bleConnectFirst());return;}
        if(heldBack(p))return;
        if(!workAllowed()){suspend();return;}if(!permissions()){notice(NEARBY_NEEDED);return;}if(!bluetoothEnabled()){notice(BLUETOOTH_OFF);return;}
        intentionalDisconnectSequence++;recordDiagnostic(ConnectionEventLog.Reason.EXPLICIT_DISCONNECT,-1);
        wanted=true;retries=0;scan(p.mac);if(scanning)identifying=true;
    }
    /** This link is a confirmed find (FindNearby.Step.FIND) at the address it was confirmed for. */
    private boolean finding(){return !findMac.isEmpty()&&gatt!=null&&findMac.equals(gatt.getDevice().getAddress());}
    /** connect(): the attempt's address, its profile's timeout tally, and whether this link is the confirmed find. */
    private void findAttempt(String profileId,String mac){
        timeouts.attempt(profileId);attemptMac=mac;findMac=mac.equals(pendingFindMac)?mac:"";pendingFindMac="";
    }
    /** close(): no link, so no find in progress. */
    private void endFind(){findMac="";}
    /**
     * The 0x74 serial on a find connection (FindNearby.serial): anything but the saved serial is refused here, before
     * the ordinary serial checks, with the find's own message; a match goes on to them and remember() saves the address.
     */
    private boolean findSerialRefused(Protocol.Frame f){
        if(!finding()||f.cmd!=0x74)return false;
        // An error or a short reply leaves nothing to compare: no verdict, so the link ends now, not at the 18 s timeout.
        if(FindNearby.serialUnreadable(f.error(),f.data.length)){findUnchecked(ConnectionEventLog.Reason.UNSUPPORTED_RESPONSE,f.error()!=0?f.error():-1);return true;}
        String received=new String(Arrays.copyOfRange(f.data,1,Math.min(18,f.data.length)),StandardCharsets.US_ASCII).replace(String.valueOf((char)0),"").trim();
        if(FindNearby.serial(profile.serial,received)==FindNearby.Serial.MATCH)return false;
        findRefused();return true;
    }
    /** remember() on a find connection whose serial matched: the new address is saved; say so once. */
    private void foundAtNewAddress(){findMac="";findNotice=M.bleFoundNewAddress(profile.shownName());notice(findNotice);}
    /** A find connection whose serial isn't the saved one: nothing saved, no retry, and no reconnect to this address. */
    private void findRefused(){
        wanted=false;identifying=false;pendingAdvertised=null;pendingAdvertisedMac="";telemetry.clear();
        findNotice=M.bleFailedFindMismatch(profile.shownName());
        failed(findNotice,false,ConnectionEventLog.Reason.IDENTITY_REJECTED,-1);
    }
    /**
     * A confirmed find whose link ended before its serial matched (FindNearby.serialUnreadable, or a failure that would
     * retry): nothing was saved. One find notice, then back to the saved address as after any failed attempt; the find
     * address was never the saved one, so the timeout tally doesn't count it.
     */
    private void findUnchecked(ConnectionEventLog.Reason reason,int code){
        endFind();findNotice=M.bleFailedFindUnchecked(profile.shownName());
        failed(findNotice,true,reason,code);
    }
    /** A confirmed find is in progress whose address isn't saved yet (remember() saves it, and ends the find, once ready). */
    private boolean findUnverified(){return !findMac.isEmpty()&&profile!=null&&!findMac.equalsIgnoreCase(profile.mac);}
    /** The link at this address reached STATE_CONNECTED (the scooter answered), whether or not it is authenticated yet. */
    private boolean answeringAt(String mac){return gatt!=null&&(mtuRequested||authenticated)&&mac!=null&&mac.equalsIgnoreCase(gatt.getDevice().getAddress());}
    /**
     * Whether Home offers Find it nearby now (FindNearby.offerHome). A link that came up at the saved address counts as
     * connected, so a card drawn before the scooter answered is stale. Recording is ScooterService's to add.
     */
    public boolean findNearbyOffered(){
        ScooterProfiles.Profile p=profiles.active();if(p!=null)timeouts.active(p.id);
        return p!=null&&p.configured()&&FindNearby.offerHome(p.mac,p.serial,wanted,timeouts.stuckOnHome(p.id),connected()||answeringAt(p.mac),simulating(),recording,mutation!=null);
    }
    /**
     * Home is (or is no longer) the page shown with Volt in front (MainActivity.watchHome): Find it nearby counts only the
     * failed attempts begun and ended in one such stay (FindNearby.Timeouts.home, the owner's rule). Main thread.
     */
    public void homeShown(boolean shown){timeouts.home(shown);}
    /** The scan's manufacturer-data model ID for this address (FindNearby.modelId), or null when none was heard. */
    public AdvertisedIdentity.Result advertisedAt(String mac){return advertisedModels.get(mac);}
    /** A scanned scooter's latest signal (discoveries() keeps each address's first result). */
    public int signal(ScanResult result){Integer latest=discoveryRssi.get(result.getDevice().getAddress());return latest==null?result.getRssi():latest;}
    /** The find's outcome to show once (found at a new address, or not this scooter), then null. */
    public Msg takeFindNotice(){Msg n=findNotice;findNotice=null;return n;}
    /**
     * A pick in the find sheet (FindNearby.pick). REFUSE and ASK send nothing; CONNECT is the ordinary connection to
     * the saved address; FIND (confirmed) connects to the new address, where only a serial equal to the saved one lets
     * remember() save it. An address saved under another profile is refused here, and by mayOffer before any owner check.
     */
    public FindNearby.Step findAt(ScanResult result,boolean confirmed){
        if(simulating()||recording||mutation!=null||result==null)return FindNearby.Step.REFUSE;
        ScooterProfiles.Profile p=profiles.active();if(p==null||!p.configured())return FindNearby.Step.REFUSE;
        String mac=result.getDevice().getAddress();
        FindNearby.Step step=FindNearby.pick(p.mac,p.serial,mac,profiles.hardwareMatch(p.id,mac,null)!=null,confirmed);
        if(step!=FindNearby.Step.CONNECT&&step!=FindNearby.Step.FIND)return step;
        pendingFindMac=step==FindNearby.Step.FIND?mac:"";
        connectDiscovered(result);
        // connect() took it, or refused first (Bluetooth off, permission): a later connection is never a find.
        pendingFindMac="";
        return step;
    }
    public void disconnect(){intentionalDisconnectSequence++;recoverableConnectionLoss=false;recordDiagnostic(ConnectionEventLog.Reason.EXPLICIT_DISCONNECT,-1);if(simulating()){state=State.DISCONNECTED;telemetry.tally.clear();clearMutation();notice(M.bleSimulationDisconnected());return;}endRecheck(ProximityFollowUp.Verdict.ABANDONED,null);wanted=false;identifying=false;handler.removeCallbacksAndMessages(null);close(State.DISCONNECTED);telemetry.clear();sessionFirmware=null;profile=null;notice(M.bleStatusDisconnected());}
    /** True only inside suspend()'s close: this link is ending because Volt paused it, not because the scooter went away. */
    private boolean ownPause;public boolean ownPause(){return ownPause;}
    /** Stop every pending connection operation; saved profiles and diagnostic history survive. */
    public void suspend(){
        if(simulating())return;
        recoverableConnectionLoss=false;wanted=false;handler.removeCallbacksAndMessages(null);fastStop();endRecheck(ProximityFollowUp.Verdict.ABANDONED,null);
        if(gatt==null&&!scanning&&state==State.DISCONNECTED&&mutation==null&&queue.isEmpty())return;
        recordDiagnostic(ConnectionEventLog.Reason.BACKGROUND_PAUSE,-1);ownPause=true;try{close(State.DISCONNECTED);}finally{ownPause=false;}notice(M.bleStatusPaused());
    }
    public void destroy(){recordDiagnostic(ConnectionEventLog.Reason.SERVICE_CLOSED,-1);recoverableConnectionLoss=false;endRecheck(ProximityFollowUp.Verdict.ABANDONED,null);if(simulating()){telemetry.clear();simulation=null;simulationChanging=false;commandResults.clear();experimentBaselines.clear();}wanted=false;close(State.DISCONNECTED);handler.removeCallbacksAndMessages(null);listener=null;try{context.unregisterReceiver(bluetoothReceiver);}catch(Exception ignored){}diagnostics.flush();}
    public void scan(){scan("");}
    /** only: a saved MAC to reconnect to (Identify), or "" for discovery. */
    private void scan(String only){
        if(simulating()){simulationUnavailable("Bluetooth discovery");return;}
        if(!workAllowed()){suspend();return;}
        if(!permissions()){notice(NEARBY_NEEDED);return;}if(!bluetoothEnabled()){notice(BLUETOOTH_OFF);return;}
        if(mutation!=null){notice(M.bleBusy());return;}
        if(gatt!=null||state==State.WAITING)close(State.DISCONNECTED);
        stopScan();discoveries.clear();advertised.clear();discoveryRssi.clear();advertisedModels.clear();identifying=false;scanner=adapter.getBluetoothLeScanner();if(scanner==null){notice(M.bleBluetoothStarting());if(!only.isEmpty())identifyFailed();return;}
        final int session=generation;final long token=++scanSequence;
        scanCallback=new ScanCallback(){@Override public void onScanResult(int t,ScanResult r){handler.post(()->{
            if(!scanning||session!=generation||token!=scanSequence||!workAllowed()||r.getScanRecord()==null)return;String mac=r.getDevice().getAddress(),name=r.getScanRecord().getDeviceName();List<ParcelUuid> services=r.getScanRecord().getServiceUuids();
            if(!only.isEmpty()&&!only.equals(mac))return;
            boolean known=profiles.hardwareMatch(null,mac,null)!=null;if(!known&&(services==null||!services.contains(new ParcelUuid(SERVICE)))&&(name==null||!name.toLowerCase(Locale.ROOT).contains("navee"))){
                // A scooter already listed keeps its latest signal from packets without its name or service ID; nothing
                // else is read from them, its model ID least of all (#487 review).
                if(discoveries.containsKey(mac)){Integer before=discoveryRssi.put(mac,r.getRssi());if(before==null||FindNearby.signalRank(before)!=FindNearby.signalRank(r.getRssi()))changed();}
                return;
            }
            // Raw AD walk only (see AdvertisedIdentity): the model ID, never the MAC bytes after it.
            AdvertisedIdentity.Result id=AdvertisedIdentity.parse(r.getScanRecord().getBytes());if(id!=null)advertised.put(mac,id);else advertised.remove(mac);
            if(!only.isEmpty()){if(id!=null){stopScan();connectDiscovered(r);}return;} // Identify waits for a packet with the model ID; the timeout reconnects
            // The first result stays (its name, its first-heard place); the latest signal moves the bars and the find sheet's
            // order, redrawn only when its bucket changes (FindNearby.signalRank), or when a model ID is first heard.
            boolean modelHeard=id!=null&&FindNearby.modelId(id.pid,id.marker)!=null&&advertisedModels.put(mac,id)==null;Integer before=discoveryRssi.put(mac,r.getRssi());
            if(!discoveries.containsKey(mac)){discoveries.put(mac,r);changed();}
            else if(modelHeard||before==null||FindNearby.signalRank(before)!=FindNearby.signalRank(r.getRssi()))changed();
        });}@Override public void onScanFailed(int code){handler.post(()->{if(!scanning||session!=generation||token!=scanSequence)return;stopScan();state=State.DISCONNECTED;notice(M.bleScanFailed(),"Scan failed ("+code+")");if(!only.isEmpty())identifyFailed();});}};
        scanning=true;state=State.SCANNING;message=M.bleStatusSearching();changed();
        try{scanner.startScan(null,new ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(),scanCallback);}catch(Exception e){stopScan();state=State.DISCONNECTED;notice(M.bleScanFailed(),"Scan failed (could not start)");if(!only.isEmpty())identifyFailed();return;}
        scanTimeout=()->{if(scanning&&session==generation&&token==scanSequence){stopScan();state=State.DISCONNECTED;
            if(!only.isEmpty()){identifying=false;connectLast();notice(M.bleModelIdNotCaptured());return;}
            notice(discoveries.isEmpty()?NOTHING_FOUND:M.bleChooseScooter());}};handler.postDelayed(scanTimeout,only.isEmpty()?14000:8000);
    }
    /** Identify could not scan: it already closed the connection, so reconnect as the timeout does. */
    private void identifyFailed(){identifying=false;handler.post(()->{if(wanted&&gatt==null&&!scanning&&workAllowed())connectLast();});}
    private void stopScan(){++scanSequence;if(scanTimeout!=null)handler.removeCallbacks(scanTimeout);scanTimeout=null;if(scanning&&scanner!=null&&scanCallback!=null)try{scanner.stopScan(scanCallback);}catch(Exception ignored){}scanning=false;scanCallback=null;}
    private void connect(ScooterProfiles.Profile p,String mac){
        if(simulating())return;
        // Every automatic reconnect ends here or in connectLast: never to a scooter whose release went out unconfirmed.
        if(heldBack(p))return;
        if(!workAllowed()){suspend();return;}
        if(!permissions()){notice(NEARBY_NEEDED);return;}if(!bluetoothEnabled()){notice(BLUETOOTH_OFF);return;}
        journal.attempt(p.id);recordDiagnostic(ConnectionEventLog.Reason.CONNECT_ATTEMPT,-1,p.id);close(State.CONNECTING);if(discoveryProfileId!=null&&!discoveryProfileId.equals(p.id))clearDiscovery();profile=p;telemetry.clear();sessionFirmware=null;pinState=null;loadResults();message=M.bleStatusConnecting();changed();
        findAttempt(p.id,mac);
        if(!mac.equals(pendingAdvertisedMac)){pendingAdvertised=null;pendingAdvertisedMac="";}
        try{gatt=adapter.getRemoteDevice(mac).connectGatt(context,false,callbacks,BluetoothDevice.TRANSPORT_LE);}catch(Exception e){failed(M.bleFailedConnection(),true,ConnectionEventLog.Reason.CONNECT_FAILED,-1);return;}
        // linkUp(), not ready(): out of sight a healthy link's status is up to 15 s old by now; one that never became ready still times out.
        int session=generation;handler.postDelayed(()->{if(session==generation&&gatt!=null&&!linkUp())failed(M.bleFailedTimedOut(),true,ConnectionEventLog.Reason.CONNECT_TIMEOUT,-1);},18000);
    }
    private void close(State next){
        // Every end of a link (failed, suspend, disconnect, a new connect): the report's drive modes and power sign describe the connection only.
        telemetry.tally.clear();
        // Keep-on's own write cut by this close is no answer from the scooter: told before its completion (KeepOnCharging.dropped).
        if(keepOnCut!=null&&mutation!=null&&mutation.request!=null&&mutation.request.origin==MutationGate.Origin.AUTOMATIC_KEEP_ON)keepOnCut.run();
        if(discovering){discovery.onDisconnect(awake());finishDiscovery();event("Compatibility check interrupted");}
        // Disconnect, Bluetooth off, background pause or service end: the test stays outstanding and is never resumed automatically.
        if(test!=null&&!test.terminal()){test.onDisconnect(now());event("Guided test interrupted");}testParked=false;
        readPolicy=null;authVariant="";
        fastStop();
        ++generation;generationStartMs=now();++writeOperation;cadence.stop();stopScan();endFind();BluetoothGatt old=gatt;gatt=null;writer=null;if(old!=null){try{old.disconnect();}catch(Exception ignored){}try{old.close();}catch(Exception ignored){}}
        // A release that went out and ends here unanswered (a drop other than the quick one, Bluetooth off, a pause, the
        // service ending, the owner's Disconnect, another scooter's connect) holds automatic reconnects to its scooter.
        if(profile!=null)releaseHolds().ended(profile.id,releaseSent(mutation));
        if(releasing(mutation)){releaseHook=null;releaseDone=null;}
        queue.clear();discoveryQueue.clear();quietReads.clear();outstandingStatusReads=0;decoder.reset();invalidFrameNoted=checksumNoted=false;if(mutation!=null){result(mutation.key,mutation.dropResult!=null?mutation.dropResult:releaseSent(mutation)?ProximityFollowUp.NOT_CHECKED_RESULT:ProximityFollowUp.closedResult(mutation.key,mutation.sent,guided(mutation),false,false));
            // A guided write's interruption is its test's journalled outcome (testOutcome).
            if(!guided(mutation))logMutation(mutation,CommandLog.closed(mutation.sent,mutation.ack),-1,null);}
        endHeld(PinReadHold.End.DISCONNECTED);clearMutation();endCommandSession();pinState=null;pinStateMs=pinReadToken=0;pinReadPending=false;authenticated=writing=mtuRequested=discovered=subscribing=subscribed=challengePending=false;authRounds=0;statusFrame=pendingStatusFrame=pendingSerialFrame=null;pendingStatusMs=0;sessionFirmware=null;bondCheckedMs=0;statusMs=motionMs=warningMs=lastFrameMs=0;statusSleptMs=frameSleptMs=pendingStatusSleptMs=cadence.slept();power.reset();pushMs=0;offLogged=false;serial="";speedRaw=driving=-1;warning=0;state=next;changed();
    }
    private void failed(String text,boolean retry,ConnectionEventLog.Reason reason,int code){
        if(simulating())return;
        // A confirmed find whose link fails before its serial matched: the find's own notice, never a silent retry.
        if(retry&&findUnverified()){findUnchecked(reason,code);return;}
        // A release that went out unconfirmed holds the reconnect (ReleaseHolds), so nothing says one is coming.
        boolean releaseHold=!releaseHolds().retries(profile==null?null:profile.id,releaseSent(mutation));
        recoverableConnectionLoss=retry&&reason!=ConnectionEventLog.Reason.COMMAND_CONFIRMATION_TIMEOUT&&!releaseHold;recordDiagnostic(reason,code);
        // The event log keeps its reason; the tally also learns whether the link ever reached STATE_CONNECTED (mtuRequested
        // until the link closes below). Bluetooth going off is never a failed attempt.
        if(profile!=null)timeouts.failed(profile.id,attemptMac,profile.mac,reason,!mtuRequested&&bluetoothEnabled());
        // A dropped lock or setting change is a safety fact; otherwise say whether a retry follows.
        // Error codes stay in the event log and diagnostics, never in the shown state.
        boolean dropped=mutation!=null;
        // A first-time connection has no verified saved address yet. Do not leave
        // onboarding waiting for a retry that cannot be scheduled: let it offer Try again.
        boolean reconnect=retry&&wanted&&workAllowed()&&profile!=null&&!profile.mac.isEmpty();
        if(releaseHold)reconnect=false;
        // A ride that ended with this scooter switched off or gone pauses automatic reconnects (OffReconnectHold).
        if(profile!=null&&offHold.held(profile.id,visible))reconnect=false;
        // A sent proximity change is not cancelled by a drop: some scooters restart Bluetooth after taking it. Its expected
        // value (and completion) waits for the automatic reconnect's first status read (confirmRecheck).
        ProximityFollowUp.Recheck next=!dropped||recheck!=null?null:ProximityFollowUp.afterDrop(mutation.key,mutation.sent,guided(mutation),reconnect,
                profile==null?null:profile.id,serial,mutation.request,mutation.target,mutation.ack,mutation.sentMs,now(),mutation.completion);
        boolean nativeDrop=reason==ConnectionEventLog.Reason.NATIVE_DISCONNECT;
        // A sent proximity change with no reconnect to check it is "not confirmed", never "cancelled" (the scooter may have taken it).
        String shown=ProximityFollowUp.dropNotice(text,dropped,dropped?mutation.key:null,dropped&&mutation.sent,dropped&&guided(mutation),next!=null,nativeDrop,reconnect);
        // A sent release is never "cancelled" either: the scooter may have taken it, and no reconnect checks it, so it
        // reads like an unchecked proximity change (the same words as MoreScreen's "didn't confirm" message).
        if(dropped&&releaseSent(mutation)){shown=text+ProximityFollowUp.NOT_CHECKED_SUFFIX;mutation.dropResult=ProximityFollowUp.NOT_CHECKED_RESULT;}
        else if(dropped)mutation.dropResult=ProximityFollowUp.closedResult(mutation.key,mutation.sent,guided(mutation),next!=null,nativeDrop);
        if(next!=null)mutation.completion=null;
        close(reconnect?State.WAITING:State.DISCONNECTED);
        if(next!=null)startRecheck(next);else if(recheck!=null&&!reconnect)endRecheck(ProximityFollowUp.Verdict.ABANDONED,null);
        notice(shown,code==-1?shown:shown+" ("+code+")");
        if(reconnect){
            int session=generation;long delay=Math.min(60000,1000L<<Math.min(6,retries++));event("Reconnect in "+delay/1000+"s");
            // Held by the time it fires (Volt left sight): no attempt, and the wait ends in DISCONNECTED (applyHold).
            handler.postDelayed(()->{if(session==generation&&wanted&&gatt==null&&workAllowed()){if(offHold.held(profile.id,visible))applyHold();else connect(profile,profile.mac);}},delay);
        }
    }
    private void notice(CharSequence text){notice(text,ConnectionText.english(text));}
    /** Shows a short state; the event log may keep a longer form (for example with an error code). */
    private void notice(CharSequence text,String logged){message=ConnectionText.notice(dropReason,text);event(logged);changed();}private void changed(){if(listener!=null)listener.changed();}
    // ---- Faster live readings (Lab; FastSpeedReads) ----
    /** This link's extra 0x71 reads; reset for each connection (fastGeneration). */
    private final FastSpeedReads fastReads=new FastSpeedReads();private final FastSpeedReads.Loop fastLoop=new FastSpeedReads.Loop();private int fastGeneration=-1;private long fastLoggedReads,fastLoggedMisses,fastSummaryMs;
    /** The loop's one runnable (close() removes it) and the read it has queued but not yet sent (pump() sends or drops it), or null. */
    private final Runnable fastTickRun=this::fastTick;private byte[] fastQueued;private boolean fastShared;
    /**
     * Faster readings in ride recordings (2.0.9; FastRecording, RideStore.FAST_ROW): the shown samples a recording keeps once
     * the next push confirms them. Offered only while a ride records (recording) on a link whose reads are showing; the
     * service's tick drains them (fastRecordingDrain). The reads also run with riding mode closed while a ride records, only
     * for readings already showing (owner, Dec 9 2026, Q1): the automatic check stays riding-mode-only (fastRecordingTick).
     */
    private final FastRecording fastRecording=new FastRecording();
    /** When the service's ride tick last called fastRecordingTick (-1 none): a ride recording, not a charge recording or a hold. */
    private long fastRideTickMs=-1;
    private boolean fastRideRecording(){return FastRecording.rideRecording(fastRideTickMs,now());}
    /** The reads' foreground (FastRecording.foreground): riding mode in front, or a ride recording with the reading showing. */
    private boolean fastSpeedForeground(){return FastRecording.foreground(visible,fastRideRecording(),fastReads.showing());}
    private boolean fastPowerForeground(){return FastRecording.foreground(visible,fastRideRecording(),fastPower.showing());}
    /**
     * Faster live power (FastPowerReads): this link's extra 0x72 reads between the 0x71 ones, the one it has queued but not
     * yet sent (pump() sends or drops it) or null, and whether the battery poll's own 0x72 joined it in the queue (send()).
     */
    private final FastPowerReads fastPower=new FastPowerReads();private byte[] fastPowerQueued;private boolean fastPowerShared;
    /** Whether 0x71 went last (they alternate). The battery poll's own 0x72 out or waiting is FastPowerReads' (other()). */
    private boolean fastSpeedLast;
    /** The one model gate for the faster reads, speed and power alike: the 0x71 speed layout (ModelRegistry.rideReadSpeed), or null. */
    private int[] fastLayout(){return ModelRegistry.rideReadSpeed(descriptor());}
    private static final long FAST_TICK_MS=50,FAST_SUMMARY_MS=60_000;
    /** The switch: on when never set (the owner, Dec 8 2026); an explicit off stays off. */
    private boolean fastEnabled(){return context.getSharedPreferences("app_settings",Context.MODE_PRIVATE).getBoolean(FastSpeedReads.KEY,FastSpeedReads.DEFAULT_ON);}
    /**
     * Whether the Lab offers Faster live readings for this scooter: its family is verified by hand
     * (ModelRegistry.rideReadSpeedKnown; a simulated model too, which never reads) or can be checked (rideReadSpeedToVerify).
     */
    public boolean fasterReadingsOffered(){DeviceDescriptor d=descriptor();return ModelRegistry.rideReadSpeedKnown(d)!=null||ModelRegistry.rideReadSpeedToVerify(d)!=null;}
    // ---- Faster live readings' automatic check (FastVerify): a family not verified by hand, per scooter ----
    /** This link's check, or null (a family verified by hand, no profile, the simulator, or not yet needed); its profile. */
    private FastVerify.Link fastCheck;private String fastCheckProfile;private long appVersionCode=-1,fastCheckSavedMs=-1;
    /** The check's counts are saved at most this often while they climb; a changed verdict and the end of a link save at once. */
    private static final long FAST_CHECK_SAVE_MS=10_000;
    private long appVersionCode(){if(appVersionCode<0){try{appVersionCode=context.getPackageManager().getPackageInfo(context.getPackageName(),0).versionCode;}catch(Exception e){appVersionCode=0;}}return appVersionCode;}
    /** The active scooter's check on this link, loaded from this phone's record (FastVerify.PREFIX), or null where none runs. */
    private FastVerify.Link fastCheck(){
        if(fastCheck!=null)return fastCheck;
        if(profile==null||ModelRegistry.rideReadSpeedToVerify(descriptor())==null)return null;
        String stored=context.getSharedPreferences("app_settings",Context.MODE_PRIVATE).getString(FastVerify.PREFIX+profile.id,null);
        fastCheck=new FastVerify.Link(FastVerify.Record.decode(stored,appVersionCode()));fastCheckProfile=profile.id;
        return fastCheck;
    }
    /**
     * Saves the record when it changed: at once for a changed verdict (noted in the connection activity) or when forced (the
     * end of a link), else at most every FAST_CHECK_SAVE_MS.
     */
    private void fastCheckSave(String before,boolean force){
        FastVerify.Link c=fastCheck;if(c==null)return;
        boolean verdict=before!=null&&!before.equals(verdicts(c.record));
        if(!verdict&&!force&&fastCheckSavedMs>=0&&now()-fastCheckSavedMs<FAST_CHECK_SAVE_MS)return;
        if(!c.takeChanged())return;
        fastCheckSavedMs=now();
        context.getSharedPreferences("app_settings",Context.MODE_PRIVATE).edit().putString(FastVerify.PREFIX+fastCheckProfile,c.record.encode()).apply();
        if(verdict)event(c.record.summary());
    }
    private static String verdicts(FastVerify.Record r){return r.speed.state+"/"+r.speed.why+"/"+r.power.state+"/"+r.power.why;}
    /** The link ended: the check keeps what it learned and lets go of this link. */
    private void fastCheckEnd(){FastVerify.Link c=fastCheck;if(c==null)return;String before=verdicts(c.record);c.end();fastCheckSave(before,true);fastCheck=null;fastCheckProfile=null;}
    /**
     * The speed reads' layout and mode for this link: a family verified by hand reads and shows; a scooter being checked
     * reads at the check's pace and shows nothing; a scooter the check VERIFIED reads and shows (until a disagreement on
     * this link); a FAILED one, or one with no check, doesn't read.
     */
    private int[] fastSpeedLayout(){
        DeviceDescriptor d=descriptor();int[] verified=ModelRegistry.rideReadSpeed(d);
        if(verified!=null){fastReads.showing(true);return verified;}
        int[] toVerify=ModelRegistry.rideReadSpeedToVerify(d);FastVerify.Link c=toVerify==null?null:fastCheck();
        if(c==null){fastReads.showing(true);return null;}
        boolean shown=c.speedShown();fastReads.showing(shown);
        return shown||c.record.speed.open()?toVerify:null;
    }
    /**
     * Whether the 0x72 reads run on this link, and in which mode: a family verified by hand reads and shows (fastLayout());
     * a scooter whose power is being checked reads at the check's pace and shows nothing; VERIFIED power reads and shows
     * (until a disagreement on this link); FAILED power, or no check, doesn't read.
     */
    private boolean fastPowerSupported(){
        if(fastLayout()!=null){fastPower.showing(true);return true;}
        FastVerify.Link c=ModelRegistry.rideReadSpeedToVerify(descriptor())==null?null:fastCheck();
        if(c==null){fastPower.showing(true);return false;}
        boolean shown=c.powerShown();fastPower.showing(shown);
        return shown||c.record.power.open();
    }
    /**
     * A screen showing the live speed says so on each refresh (riding mode); the extra reads run while one has within
     * FastSpeedReads.SHOWN_HOLD_MS, and stop on their own once none has.
     */
    public void liveSpeedShown(){if(simulating())return;fastReads.shown(now());fastPower.shown(now());if(fastLoop.start(fastEnabled()))handler.post(fastTickRun);}
    /**
     * The service's recording tick (each second while a ride records): the reads that are showing on this link (never a
     * scooter being checked: its showing() is false) count as shown, so they keep running with riding mode closed or the
     * screen off, and stop within SHOWN_HOLD_MS once the recording ends. Never in a simulation.
     */
    public void fastRecordingTick(){
        if(simulating())return;
        long t=now();fastRideTickMs=t;
        if(!fastEnabled()||state!=State.READY)return;
        fastLink();fastReads.layout(fastSpeedLayout());fastPower.supported(fastPowerSupported());
        boolean any=false;
        if(fastReads.supported()&&fastReads.showing()&&fastReads.stop()==FastSpeedReads.Stop.NONE){fastReads.shown(t);any=true;}
        if(fastPower.supported()&&fastPower.showing()&&fastPower.stop()==FastSpeedReads.Stop.NONE){fastPower.shown(t);any=true;}
        if(any&&fastLoop.start(true))handler.post(fastTickRun);
    }
    /**
     * The confirmed fast samples for the frame at mono (RideStore.sample). A reading whose use stopped on this link, that the
     * check struck, or the switch off, drops what it held and records nothing more until the next link; one not showing yet
     * (being checked) holds nothing and starts once its verdict shows it (FastRecording.keep). Empty in a simulation (the
     * simulator never runs the fast loop).
     */
    public List<RideStore.Fast> fastRecordingDrain(long mono){
        if(simulating())return Collections.emptyList();
        boolean on=fastEnabled();
        // The check's strike is read here, not from showing() (refreshed only on the next fast tick), so the samples the
        // striking push confirmed never leave; a reading not showing yet stays open for a verdict mid-ride (#1057 r1, F01/F05).
        FastVerify.Link c=fastCheck;
        fastRecording.keep(true,on,fastReads.stop(),c!=null&&c.stopped(true),fastReads.showing());fastRecording.keep(false,on,fastPower.stop(),c!=null&&c.stopped(false),fastPower.showing());
        fastRecording.expire(now());
        return fastRecording.drain(mono);
    }
    /** Drops every fast sample held for the recording (ride start and stop, a gap or heartbeat tick, a profile change). */
    public void fastRecordingClear(){fastRecording.clear();}
    /** The ride ended: no more offers, and the reads riding mode doesn't hold stop within SHOWN_HOLD_MS. */
    public void fastRecordingEnded(){fastRideTickMs=-1;fastRecording.clear();}
    /** The newest 0x71 speed accepted for showing (km/h) and when (elapsed ms), or null / -1. Never a recording's input. */
    public Double fastSpeedKmh(){return fastGeneration==generation&&state==State.READY?fastReads.sampleKmh():null;}
    public long fastSpeedMs(){return fastGeneration==generation&&state==State.READY?fastReads.sampleMs():-1;}
    /** The newest 0x72 power accepted for showing (W, regen negative) and when (elapsed ms), or null / -1. Never a recording's input. */
    public Double fastPowerW(){return fastGeneration==generation&&state==State.READY?fastPower.sampleW():null;}
    public long fastPowerMs(){return fastGeneration==generation&&state==State.READY?fastPower.sampleMs():-1;}
    /** The stillness gates' moving evidence from the 0x71 answers (FastSpeedReads.movingKmh: kept through a drop or a stop until it ages out), or null / -1. */
    public Double fastMovingKmh(){return fastGeneration==generation&&state==State.READY?fastReads.movingKmh():null;}
    public long fastMovingMs(){return fastGeneration==generation&&state==State.READY?fastReads.movingMs():-1;}
    /** Riding mode's Max share from the 0x71 answers: shown speeds a later push agreed with, since the session opened (FastSpeedReads.top), or null. */
    public Double fastSpeedTop(long sinceMs){return fastGeneration==generation&&state==State.READY?fastReads.top(sinceMs):null;}
    /** The tune menu's look at the 0x71 speeds (FastSpeedReads.takePeak): the newest while fresh, or the peak since its last look when higher; or null. */
    public Double takeFastSpeedPeak(long nowMs){return fastGeneration==generation&&state==State.READY?fastReads.takePeak(nowMs):null;}
    /** A write in flight or waiting (every write is the admitted mutation), a PIN read, a test or a model check. */
    private boolean fastWriteBusy(){return mutation!=null||pinReadPending||testing()||discovering;}
    /** The link the extra reads run on: ready, signed in and allowed to work. */
    private boolean fastReady(){return !simulating()&&state==State.READY&&authenticated&&gatt!=null&&workAllowed();}
    private void fastLink(){if(fastGeneration==generation)return;fastSummary(true);fastCheckEnd();fastGeneration=generation;fastRecording.open();fastReads.reset(fastSpeedLayout());fastPower.reset(fastPowerSupported());fastLoggedReads=fastLoggedMisses=0;}
    /**
     * The speed layout again, from the model known now, on this link's reads: when the model becomes known (remember(),
     * READY) and at a 0x71 reply that finds none. fastLink() can run at the radio before the scooter is identified, and with
     * faster readings off fastTick() never sets it again, so a moving reply would be no evidence (#1032 r2, F01; rule 1).
     */
    private void fastSpeedModel(){if(fastGeneration==generation)fastReads.layout(fastSpeedLayout());}
    /** Whether another sender's 0x71 or 0x72 reaching the radio now would be skipped (FastSpeedReads.other, FastPowerReads.other). */
    private boolean fastSkips(int cmd){if(cmd!=FastSpeedReads.CMD&&cmd!=FastPowerReads.CMD)return false;fastLink();return cmd==FastSpeedReads.CMD?fastReads.skips(now()):fastPower.skips(now());}
    /**
     * A 0x71 or 0x72 reply before the link is READY (the connection's own reads, tracked at the radio): it answers its read
     * in the trackers as one after READY would, so an answered read never stays counted (#1032 r2, F02). Nothing else here
     * takes it before READY.
     */
    private void fastEarly(Protocol.Frame f){
        if(f.cmd!=FastSpeedReads.CMD&&f.cmd!=FastPowerReads.CMD)return;
        fastLink();byte[] payload=f.data.length>0?Arrays.copyOfRange(f.data,1,f.data.length):new byte[0];
        if(f.cmd==FastSpeedReads.CMD){if(!fastReads.supported())fastSpeedModel();fastReads.answered(f.error(),payload,now());}
        else fastPower.answered(f.error(),payload,telemetry.currentSignState(),now());
    }
    private void fastTick(){
        long t=now();fastLink();fastReads.layout(fastSpeedLayout());fastReads.expire(t);fastPower.supported(fastPowerSupported());fastPower.expire(t);
        if(fastQueued!=null&&!queued(fastQueued))fastQueued=null;
        if(fastPowerQueued!=null&&!queued(fastPowerQueued))fastPowerQueued=null;
        boolean ready=fastReady();
        boolean wanted=fastReads.wanted(fastEnabled(),ready,fastSpeedForeground(),t),powerWanted=fastPower.wanted(fastEnabled(),ready,fastPowerForeground(),t);
        if(!fastLoop.keep(wanted||powerWanted,fastReads.outstanding()||fastPower.outstanding(),fastQueued!=null||fastPowerQueued!=null)){fastSummary(true);return;}
        // Queued, it counts as asked only when pump() sends it (its answer is due from then); a read the queue already held
        // (send()'s duplicate check) or refused is no read of ours.
        // The 0x71 read waits while the 0x72 read is queued or out, and the 0x72 read while the 0x71 one is, so they alternate
        // with one extra read on the link at a time.
        // When both are due they take turns (fastSpeedLast), so a slow 0x71 reply can't starve the 0x72 read. A model being
        // checked (not verified by hand) asks 0x71 only while the read policy still sends it (docs/development-notes.md).
        // Neither read goes while another of its opcode is out or waiting for its late answer, ours or another sender's (the
        // battery poll's 0x72, a refresh's 0x71): their replies can't cross (FastSpeedReads.free, FastPowerReads.free).
        boolean speedAllowed=fastLayout()!=null||readPolicy!=null&&readPolicy.allowed(FastSpeedReads.CMD);
        boolean speedDue=speedAllowed&&fastQueued==null&&fastPowerQueued==null&&!fastPower.outstanding()&&fastReads.due(wanted,fastWriteBusy(),t);
        boolean powerDue=fastPowerQueued==null&&fastPower.due(powerWanted,readPolicy!=null&&readPolicy.allowed(FastPowerReads.CMD),fastWriteBusy(),fastQueued!=null||fastReads.outstanding(),t);
        if(speedDue&&(!powerDue||!fastSpeedLast)){fastSpeedLast=true;byte[] frame=Protocol.frame(FastSpeedReads.CMD,null);fastQueued=frame;fastShared=false;send(frame);if(fastQueued==frame&&!queued(frame))fastQueued=null;}
        else if(powerDue){fastSpeedLast=false;byte[] frame=Protocol.frame(FastPowerReads.CMD,null);fastPowerQueued=frame;fastPowerShared=false;send(frame);if(fastPowerQueued==frame&&!queued(frame))fastPowerQueued=null;}
        if(t-fastSummaryMs>=FAST_SUMMARY_MS)fastSummary(false);
        handler.postDelayed(fastTickRun,FAST_TICK_MS);
    }
    /**
     * Every end of a link (close()) and a pause that cancels the handler's work (suspend()): the loop ends with them, so the
     * next link's riding-mode refresh (liveSpeedShown) starts it again.
     */
    private void fastStop(){handler.removeCallbacks(fastTickRun);fastLoop.stop();fastCheckEnd();fastQueued=null;fastPowerQueued=null;}
    private boolean queued(byte[] frame){for(byte[] q:queue)if(q==frame)return true;return false;}
    /** The connection activity's counts (numbers only): once a minute while reading, and when the reads end. */
    private void fastSummary(boolean ending){
        long reads=fastReads.reads()+fastPower.reads(),misses=fastReads.misses()+fastPower.misses();
        if(reads==fastLoggedReads&&misses==fastLoggedMisses){fastSummaryMs=now();return;}
        fastLoggedReads=reads;fastLoggedMisses=misses;fastSummaryMs=now();event(fastReads.summary(fastPower));
        if(fastCheck!=null)event(fastCheck.record.summary());
    }
    /**
     * A received frame, before telemetry: the pushes' speed and power for the cross-checks, and a 0x71 or 0x72 answer. False:
     * telemetry doesn't take it (the extra 0x72 read's own answer, so every reading but riding mode's shown power stays on
     * the push and the battery poll as before); an answer shared with the poll's own 0x72 (send()), or a timed-out read's late
     * answer, goes on to telemetry.
     */
    private boolean fastFrame(Protocol.Frame f){
        fastLink();
        int cmd=f.cmd;
        FastVerify.Link check=fastCheck();String verdicts=check==null?null:verdicts(check.record);
        if((cmd==0x91||cmd==0x92)&&f.error()==0&&f.data.length>=(cmd==0x91?4:5)){
            double kmh=cmd==0x91?(f.data[3]&255):((f.data[3]&255)|(f.data[4]&255)<<8)/10.0;
            long drops=fastReads.disagreements();FastSpeedReads.Stop before=fastReads.stop();
            fastReads.pushed(kmh,now());fastRecording.speedPush(kmh,now());if(check!=null)check.speedReport(kmh,now());
            // A push that drops the chain (it disagreed with the answers) is one answer that didn't agree (judged like one,
            // between two steady reports); a stop it raises reaches the check as one raised by an answer does.
            if(check!=null&&fastReads.disagreements()!=drops)check.speedDisagreed(now(),now());
            if(before!=fastReads.stop()){if(check!=null)check.speedStop(fastReads.stop());fastSummary(true);}
        }
        // Every 0x71 reply: answered() matches it to its own read in order (a timed-out read's late answer never takes the
        // newer read's place), and one nobody here asked for still gives moving evidence (iPhone port's review of #1019, r2 F14).
        if(cmd==FastSpeedReads.CMD){
            if(!fastReads.supported())fastSpeedModel();
            FastSpeedReads.Stop before=fastReads.stop();long drops=fastReads.disagreements();long shownBefore=fastReads.sampleMs();
            fastReads.answered(f.error(),f.data.length>0?Arrays.copyOfRange(f.data,1,f.data.length):new byte[0],now());
            // A new shown speed waits for the next push in the recording (FastRecording).
            Double shownKmh=fastReads.sampleKmh();
            if(fastRideRecording()&&!fastWriteBusy()&&shownKmh!=null&&fastReads.sampleMs()!=shownBefore)fastRecording.offerSpeed(shownKmh,fastReads.answerAskedMs(),fastReads.sampleMs());
            // The check judges each unwrapped answer (shown or not) against the reports either side of it when it was asked
            // after the first and landed before the second; a dropped chain is one that didn't agree, and a stop is evidence.
            // Every answer's byte, sure of its band or not: one under walking pace ends the descent's moving segment.
            Double wire=fastReads.wireKmh();
            if(check!=null&&wire!=null)check.speedRead(wire,fastReads.answerAskedMs());
            Double kmh=fastReads.checkKmh();
            if(check!=null&&kmh!=null)check.speedAnswer(kmh,fastReads.answerAskedMs(),now());
            if(check!=null&&fastReads.disagreements()!=drops)check.speedDisagreed(fastReads.answerAskedMs(),now());
            if(before!=fastReads.stop()){if(check!=null)check.speedStop(fastReads.stop());fastSummary(true);}
            // Its moving evidence closes a held change now: it ages out (1.5 s) before a zero push does, so a look only at the
            // next push or the send could miss it (review of #1019, finding 2). After every 0x71 reply, late or not ours too.
            lookAtHeldChange();
        }
        if(cmd==0x90&&f.error()==0&&f.data.length>1){
            FastPowerReads.Sample p=FastPowerReads.push(Arrays.copyOfRange(f.data,1,f.data.length),telemetry.currentSignState());
            if(p!=null){
                FastSpeedReads.Stop before=fastPower.stop();
                fastPower.pushed(p.volts,p.amps,now());if(check!=null)check.powerReport(p.volts,p.amps,now());
                // A push can stop the reads (a held answer it disagrees with): the check hears it as from an answer.
                if(before!=fastPower.stop()){if(check!=null)check.powerStop(FastVerify.Link.why(fastPower.stop()));fastSummary(true);}
                // The push judges the power samples a recording holds (FastRecording).
                fastRecording.powerPush(p.volts,p.amps,now());
            }
        }
        // Every 0x72 reply, its one possible owner (FastPowerReads.reply): the poll's own read's answer (NONE) only resets the
        // faster reads' misses in a row and lets them go again; a faster read's is matched as below.
        if(cmd==FastPowerReads.CMD){
            // Telemetry takes a shared or a late answer as the poll's would; the faster read's own answer only riding mode.
            FastPowerReads.Reply power=fastPower.reply(now());
            boolean feed=power!=FastPowerReads.Reply.OWN;FastSpeedReads.Stop before=fastPower.stop();
            byte[] payload=f.data.length>0?Arrays.copyOfRange(f.data,1,f.data.length):new byte[0];
            long powerShownBefore=fastPower.sampleMs();
            fastPower.answered(f.error(),payload,telemetry.currentSignState(),now());
            if(fastRideRecording()&&!fastWriteBusy()&&fastPower.sampleMs()>=0&&fastPower.sampleMs()!=powerShownBefore)fastRecording.offerPower(fastPower.sampleVolts(),fastPower.sampleAmps(),fastPower.sampleAskedMs(),fastPower.sampleMs());
            // The check judges every answer of the layout's length (FastPowerReads shows only those near the push); a stop is
            // its evidence too.
            if(check!=null&&(power==FastPowerReads.Reply.OWN||power==FastPowerReads.Reply.SHARED)&&before==FastSpeedReads.Stop.NONE&&f.error()==0&&payload.length==FastPowerReads.LENGTH){
                FastPowerReads.Sample s=FastPowerReads.decode(payload,FastPowerReads.VOLTAGE_AT,FastPowerReads.CURRENT_AT,telemetry.currentSignState());
                if(s!=null)check.powerAnswer(s.volts,s.amps,fastPower.askedMs(),now());
            }
            if(before!=fastPower.stop()){if(check!=null)check.powerStop(FastVerify.Link.why(fastPower.stop()));fastSummary(true);}
            if(check!=null)fastCheckSave(verdicts,false);
            return feed;
        }
        if(check!=null)fastCheckSave(verdicts,false);
        return true;
    }
    private void event(String text){SimpleDateFormat f=new SimpleDateFormat("HH:mm:ss",Locale.ROOT);String line=f.format(new Date())+"  "+text;events.add(line);while(events.size()>180)events.remove(0);if(profile!=null)journal.line(profile.id,line);}
    private static long now(){return SystemClock.elapsedRealtime();}
    /**
     * The awake clock (SystemClock.uptimeMillis, which stops in deep sleep; the poll chain's Timer.awake()). Whatever judges a
     * request's silence by its own timeout (ReadPolicy's 2.5 s, the compatibility check's attempts and cap) runs on it, so a
     * phone asleep with a read outstanding never counts the sleep as the scooter ignoring it. Ages that show or admit stay on now().
     */
    private static long awake(){return SystemClock.uptimeMillis();}
    private final BluetoothGattCallback callbacks=new BluetoothGattCallback(){
        @Override public void onConnectionStateChange(BluetoothGatt g,int code,int connection){handler.post(()->{
            if(g!=gatt)return;
            // The UT5 MAX answers a release by ending the link (OwnerRelease.afterDrop): checked before anything else reads the drop.
            if((code!=0||connection==BluetoothProfile.STATE_DISCONNECTED)&&releaseQuickDrop(code))return;
            if(!workAllowed()){suspend();return;}if(code!=0||connection==BluetoothProfile.STATE_DISCONNECTED){failed(M.bleFailedConnectionLost(),true,ConnectionEventLog.Reason.NATIVE_DISCONNECT,code);return;}
            if(connection==BluetoothProfile.STATE_CONNECTED&&!mtuRequested){mtuRequested=true;message=M.bleStatusConnecting();changed();if(!g.requestMtu(185))discover(g);}
        });}
        @Override public void onMtuChanged(BluetoothGatt g,int value,int code){handler.post(()->{if(g==gatt){if(!workAllowed()){suspend();return;}mtu=value;event("Bluetooth MTU "+value);discover(g);}});}
        @Override public void onServicesDiscovered(BluetoothGatt g,int code){handler.post(()->{
            if(g!=gatt||subscribing)return;if(!workAllowed()){suspend();return;}BluetoothGattService s=g.getService(SERVICE);if(code!=0||s==null){failed(M.bleFailedUnsupportedScooter(),false,ConnectionEventLog.Reason.SERVICE_DISCOVERY_FAILED,code);return;}
            writer=s.getCharacteristic(WRITE);BluetoothGattCharacteristic n=s.getCharacteristic(NOTIFY);if(writer==null||n==null){failed(M.bleFailedUnsupportedScooter(),false,ConnectionEventLog.Reason.SERVICE_DISCOVERY_FAILED,-1);return;}
            BluetoothGattDescriptor d=n.getDescriptor(CCCD);if(d==null||!g.setCharacteristicNotification(n,true)){failed(M.bleFailedConnection(),true,ConnectionEventLog.Reason.NOTIFICATION_FAILED,-1);return;}
            subscribing=true;int result;if(Build.VERSION.SDK_INT>=33)result=g.writeDescriptor(d,BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE);else{d.setValue(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE);result=g.writeDescriptor(d)?0:-1;}if(result!=0)failed(M.bleFailedConnection(),true,ConnectionEventLog.Reason.NOTIFICATION_FAILED,result);
        });}
        @Override public void onDescriptorWrite(BluetoothGatt g,BluetoothGattDescriptor d,int code){handler.post(()->{if(g!=gatt||subscribed)return;if(!workAllowed()){suspend();return;}if(code!=0){failed(M.bleFailedConnection(),true,ConnectionEventLog.Reason.NOTIFICATION_FAILED,code);return;}subscribed=true;authenticate();});}
        @Override public void onCharacteristicChanged(BluetoothGatt g,BluetoothGattCharacteristic c,byte[] value){byte[] copy=value.clone();handler.post(()->{if(g==gatt&&c.getUuid().equals(NOTIFY))incoming(copy);});}
        @Override public void onCharacteristicChanged(BluetoothGatt g,BluetoothGattCharacteristic c){if(Build.VERSION.SDK_INT<33&&c.getValue()!=null){byte[] copy=c.getValue().clone();handler.post(()->{if(g==gatt&&c.getUuid().equals(NOTIFY))incoming(copy);});}}
        @Override public void onCharacteristicWrite(BluetoothGatt g,BluetoothGattCharacteristic c,int code){handler.post(()->{if(g!=gatt)return;if(!workAllowed()){suspend();return;}writing=false;++writeOperation;if(code!=0){failed(M.bleFailedSend(),true,ConnectionEventLog.Reason.WRITE_FAILED,code);return;}handler.postDelayed(BleController.this::pump,80);});}
    };
    private void discover(BluetoothGatt g){if(simulating())return;if(g!=gatt||discovered)return;if(!workAllowed()){suspend();return;}discovered=true;if(!g.discoverServices())failed(M.bleFailedConnection(),true,ConnectionEventLog.Reason.SERVICE_DISCOVERY_FAILED,-1);}
    private void authenticate(){if(simulating())return;if(!workAllowed()){suspend();return;}if(profile==null||++authRounds>3){failed(M.bleFailedOwnerCheck(),false,ConnectionEventLog.Reason.AUTHENTICATION_FAILED,-1);return;}
        if(gatt==null||!mayOffer(gatt.getDevice().getAddress()))return;
        state=State.AUTHENTICATING;message=M.bleStatusCheckingOwner();authenticated=false;challengePending=false;changed();
        send(Protocol.auth(Protocol.fromHex(profile.identity),1,profile.role));}
    /**
     * Whether this profile's owner key may go to the scooter at address; if not, the link has failed with no reconnect.
     * Hardware saved under another profile is refused first, as remember() refuses it after the owner check: an unowned
     * (reset) scooter would take the key and drop the saved profile's. Then a key Volt made is tied to the first scooter
     * offered it, on disk before the frame (OnboardingScreen.keyOffered): another scooter is refused while the tie stands,
     * and a tie that can't be saved sends nothing. The tie governs only until a scooter address is saved on the profile
     * (remember()); after that the saved address and serial govern, as for any key. An advertised model ID read for
     * this address is dropped (null; a new scan result resets its address).
     */
    private boolean mayOffer(String address){
        ScooterProfiles.Profile saved=profiles.hardwareMatch(profile.id,address,null);
        Msg refused=saved!=null?M.bleFailedOtherSaved(saved.name):null;
        if(refused==null)switch(OnboardingScreen.keyOffered(context,profile.id,profile.mac,address)){
            case ELSEWHERE:refused=M.bleFailedNewKeyElsewhere();break;
            case UNSAVED:refused=M.bleFailedNewKeyUnsaved();break;
            default:return true;
        }
        wanted=false;identifying=false;pendingAdvertised=null;telemetry.clear();
        failed(refused,false,ConnectionEventLog.Reason.IDENTITY_REJECTED,-1);return false;
    }
    /** This link's scooter refused this profile's owner key: a made key tied to it is untied (OnboardingScreen.keyRefused), then the link fails. */
    private void ownerRefused(int code){ownerRefused(gatt==null?null:gatt.getDevice().getAddress(),code);}
    private void ownerRefused(String address,int code){OnboardingScreen.keyRefused(context,profile.id,address);failed(OWNER_REJECTED,false,ConnectionEventLog.Reason.AUTHENTICATION_FAILED,code);}
    private void send(byte[] frame){send(frame,null);}
    /** A read for the connected notice alone (ReadPolicy.noticeBattery): marked quiet unless the same read is already queued. */
    private void sendQuietly(byte[] frame){quietReads.add(frame);send(frame);boolean queued=false;for(byte[] q:queue)queued|=q==frame;if(!queued)quietReads.remove(frame);}
    private void send(byte[] frame,DiscoveryCoordinator owner){if(simulating())return;if(!workAllowed()||gatt==null||writer==null)return;
        // Last line of defence: a write that is not the admitted mutation never reaches the queue.
        if(!MutationGate.mayTransmit(frame,mutation==null?null:mutation.bytes)){event("Unadmitted write dropped");return;}if(frame.length==7&&(frame[3]&255)==0x70)cadence.requested();if(frame.length==7)for(byte[] existing:queue)if(discoveryQueue.get(existing)==owner&&Arrays.equals(frame,existing)){if(existing==fastPowerQueued&&frame!=existing)fastPowerShared=true;if(existing==fastQueued&&frame!=existing)fastShared=true;return;}if(owner!=null)discoveryQueue.put(frame,owner);if(frame.length>7&&authenticated)queue.addFirst(frame);else queue.addLast(frame);pump();}
    private void pump(){
        if(simulating()){queue.clear();discoveryQueue.clear();quietReads.clear();writing=false;return;}
        if(!workAllowed()||writing||queue.isEmpty()||gatt==null||writer==null)return;byte[] frame=queue.removeFirst();int cmd=frame[3]&255;int type=(writer.getProperties()&BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE)!=0?BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE:BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT;
        DiscoveryCoordinator owner=discoveryQueue.remove(frame);boolean quiet=quietReads.remove(frame);
        // Admission at enqueue time can expire while another GATT write is in flight.
        // Recheck at the actual radio boundary, excluding only this mutation's own busy flag.
        if(!MutationGate.mayTransmit(frame,mutation==null?null:mutation.bytes)){event("Unadmitted queued write dropped");pump();return;}
        if(mutation!=null&&Arrays.equals(frame,mutation.bytes)&&!admitQueuedMutation()){pump();return;}
        // The check's own 0x71 or 0x72 that a faster read's late window would skip (FastSpeedReads.other) doesn't go and is no
        // attempt: the check asks for it again once the window closes, so it never ends silent for it (#1032 r2, F03).
        if(owner!=null&&discovering&&owner==discovery&&fastSkips(cmd)){owner.skipped(cmd,awake());pump();return;}
        if(owner!=null&&(!discovering||owner!=discovery||!owner.transmitted(cmd,awake()))){pump();return;}
        // Faster live readings' read waits for no write: one started since it was queued drops it here (never the write), as
        // does riding mode closing or Volt leaving the screen since then (FastSpeedReads.send; review of #1019, F06). One
        // another read joined (a diagnostics refresh's 0x71) still goes, as that one would, just not as ours (#1027, F02).
        // Another sender's 0x71 (a refresh's, the connection's probe; or our queued one it joined that no longer goes as ours)
        // joins our read out or waits out our late window, so no two 0x71 reads cross (FastSpeedReads.other; #1032 rule 2).
        if(frame==fastQueued){fastQueued=null;boolean shared=fastShared;fastShared=false;if(!fastReads.send(fastReads.wanted(fastEnabled(),fastReady(),fastSpeedForeground(),now()),fastWriteBusy(),now())&&(!shared||fastReads.other(now())!=FastSpeedReads.Other.SEND)){pump();return;}}
        else if(frame.length==7&&cmd==FastSpeedReads.CMD){fastLink();if(fastReads.other(now())!=FastSpeedReads.Other.SEND){pump();return;}}
        // The same for the extra 0x72 read, a write, no longer wanted or another 0x72 out or waiting, unless the battery poll's
        // own joined it (then it goes as the poll's would).
        boolean fastPowerOwn=false;
        if(frame==fastPowerQueued){fastPowerQueued=null;fastPowerOwn=!fastPowerShared;if((fastWriteBusy()||!fastPower.wanted(fastEnabled(),fastReady(),fastPowerForeground(),now())||!fastPower.free(now()))&&fastPowerOwn){pump();return;}long asked=now();fastRecording.asked(fastWriteBusy(),asked);fastPower.asked(asked,fastPowerShared);fastPowerShared=false;}
        // The battery poll's own 0x72 never crosses a faster one (FastPowerReads.other; #1032 rule 3). While the extra one is
        // out it joins that one (its reply goes on to the readings as the poll's would; review of 90cc5cc, F05), and the joined
        // poll's read counts for the read policy from here. While a faster one waits for its late answer it doesn't go, and
        // nothing is asked of the policy. Else it goes, and the faster reads wait for its reply or its window.
        else if(frame.length==7&&cmd==FastPowerReads.CMD){fastLink();FastSpeedReads.Other other=fastPower.other(now());
            if(other==FastSpeedReads.Other.JOIN&&readPolicy!=null)readPolicy.requested(cmd,awake(),quiet&&!(visible||recording||batteryWatch()));
            if(other!=FastSpeedReads.Other.SEND){pump();return;}}
        // Quiet only while still out of sight with no battery watch or recording: in sight the read counts as before. The
        // faster 0x72 read alone is not the battery poll's: its request and reply never decide the poll's suppression
        // (FastPowerReads.Reply; iPhone port's review of #1019, round 2, finding 2).
        if(frame.length==7&&readPolicy!=null&&!fastPowerOwn)readPolicy.requested(cmd,awake(),quiet&&!(visible||recording||batteryWatch()));
        if(frame.length==7&&cmd==0x70){outstandingStatusReads++;if(test!=null&&!test.terminal())test.onReadRequested(cmd,now());}
        writing=true;if(mutation!=null&&Arrays.equals(frame,mutation.bytes)){mutation.sent=true;mutation.sentMs=now();long token=mutation.token;int s=generation;handler.postDelayed(()->mutationTimeout(s,token),6500);}
        // Every PIN read is counted on its link and its timeout noted, so a late answer to it is known (#964 review).
        if(cmd==0x7a){int link=generation;long read=pinReadSequence+1;pinReads.sent(read,link);handler.postDelayed(()->{if(link==generation)pinReads.timedOut(read,now());},4500);}
        if(cmd==0x7a){pinReadPending=true;fastRecording.write(now());pinReadToken=mutation!=null&&mutation.ack?mutation.token:0;int s=generation;long request=++pinReadSequence;handler.postDelayed(()->{if(s==generation&&request==pinReadSequence&&pinReadPending){pinReadPending=false;logCommand(CommandLog.Kind.READ,null,"pin",-1,CommandLog.Outcome.TIMEOUT,-1,null,null,4500);pinReadMissing();endHeld(PinReadHold.End.READ_TIMED_OUT);}},4500);}
        // The extra reads' frames (several a second) are counted in one line instead (fastSummary), so the activity keeps its history.
        if(!ScooterCommands.sensitiveCommand(cmd)&&!(cmd==FastSpeedReads.CMD&&fastLoop.running())&&!fastPowerOwn)event(String.format(Locale.ROOT,"Send 0x%02X (%d bytes)",cmd,frame.length));
        int result;if(Build.VERSION.SDK_INT>=33)result=gatt.writeCharacteristic(writer,frame,type);else{writer.setWriteType(type);writer.setValue(frame);result=gatt.writeCharacteristic(writer)?0:-1;}
        if(result!=0){writing=false;if(mutation!=null&&Arrays.equals(frame,mutation.bytes))mutation.sent=false;failed("Send failed",true,ConnectionEventLog.Reason.WRITE_FAILED,result);return;}
        if(mutation!=null&&Arrays.equals(frame,mutation.bytes)&&mutation.sentHook!=null){Runnable hook=mutation.sentHook;mutation.sentHook=null;hook.run();}
        int op=++writeOperation,session=generation;handler.postDelayed(()->{if(session==generation&&writing&&op==writeOperation)failed(M.bleFailedSend(),true,ConnectionEventLog.Reason.WRITE_TIMEOUT,-1);},3500);
    }
    private boolean admitQueuedMutation(){
        Mutation pending=mutation;
        if(pending==null||pending.sent)return false;
        CapabilityResolver.Runtime rt=runtime(pending.key);rt.busy=false;
        CapabilityResolver.Decision d=duringDiscovery(MutationGate.check(pending.request,descriptor(),status(),rt));
        boolean stillHeld=pending.sendCondition==null||pending.sendCondition.holds();
        if(d.available()&&!stillHeld)d=CapabilityResolver.withReason(d,CapabilityResolver.Reason.MOVING);
        boolean unchanged=pending.variant==null||d.variant!=null&&pending.variant.id.equals(d.variant.id);
        if(guided(pending))unchanged&=test!=null&&!test.terminal()&&test.awaitingWrite()
                &&test.feature.equals(pending.key)&&profile()!=null&&test.profileId.equals(profile().id)
                &&test.restoring()==(pending.request.origin==MutationGate.Origin.GUIDED_RESTORE);
        if(d.available()&&unchanged&&pending.request.kind==MutationGate.Kind.SET){
            try{byte[] current=d.variant.decode==FeatureVariant.Decode.UT5_FEATURE
                    ?ScooterCommands.set(pending.key,pending.target,statusFrame):d.variant.encode(pending.target);
                unchanged=Arrays.equals(current,pending.bytes);
            }catch(IllegalArgumentException invalid){unchanged=false;}
        }
        if(pending.request.kind==MutationGate.Kind.PIN_ENABLE)
            unchanged&=pinFresh()&&(pending.target!=0||!Integer.valueOf(1).equals(featureValue("proximity_key")));
        if(d.available()&&unchanged&&guided(pending))unchanged=test.admitsQueuedWrite(status(),now());
        if(d.available()&&unchanged)return true;
        if(guided(pending)&&test!=null&&!test.terminal())test.onWriteRefused(now());
        clearMutation();result(pending.key,RESULT_CANCELLED);
        if(!stillHeld&&pending.conditionClosed!=null)pending.conditionClosed.run();
        if(!d.available())refused(pending.request,d);else{logMutation(pending,CommandLog.Outcome.CANCELLED,-1,null);notice(M.bleSettingChangedWaiting());}
        if(guided(pending))stepTest();
        return false;
    }
    /** A 0x7a answer that shows the scooter as the acknowledged PIN write asked, while that write waits for its readback. */
    private boolean ownPinReadback(Protocol.Frame f){return f.cmd==0x7a&&profile.role==0&&mutation!=null&&mutation.key.equals(PinReadHold.PIN)&&mutation.sent&&mutation.ack&&pinReadToken==mutation.token&&ScooterCommands.pinReadbackMatches(f,mutation.target==1,mutation.desiredPin,true);}
    private void lookAtHeldChange(){if(mutation!=null&&!mutation.sent&&mutation.sendCondition!=null)mutation.sendCondition.holds();}
    private void incoming(byte[] bytes){
        if(simulating())return;
        if(!workAllowed())return;
        long invalid=decoder.invalidFrames();List<Protocol.Frame> frames=decoder.feed(bytes);
        // Dropped replies used to vanish silently (the N65i's checksum); say so once per connection.
        if(decoder.invalidFrames()>invalid&&!invalidFrameNoted){invalidFrameNoted=true;event("Ignored a scooter reply that failed its checks");}
        if(!checksumNoted&&decoder.checksum()==Protocol.Checksum.AFTER_HEADER){checksumNoted=true;event("Scooter replies use the header-free checksum");}
        for(Protocol.Frame f:frames){
            lastFrameMs=now();frameSleptMs=cadence.slept();if(f.flag!=0){failed(M.bleFailedUnsupportedFirmware(),false,ConnectionEventLog.Reason.UNSUPPORTED_RESPONSE,-1);return;}
            boolean fastPowerOwn=f.cmd==FastPowerReads.CMD&&fastGeneration==generation&&fastPower.reply(now()).own();
            if(!ScooterCommands.sensitiveCommand(f.cmd)&&!(f.cmd==FastSpeedReads.CMD&&fastLoop.running())&&!fastPowerOwn)event(String.format(Locale.ROOT,"Receive 0x%02X · status %d · %d bytes",f.cmd,f.error(),f.data.length-1));
            if(f.cmd==0x30){
                if(f.error()!=0){ownerRefused(f.error());return;}
                if(f.data.length>1){authVariant=CompatibilityReport.authVariant(f.data.length,f.data[1]&255);try{send(Protocol.challengeResponse(f,1));challengePending=true;}catch(Exception e){failed(M.bleFailedOwnerCheck(),false,ConnectionEventLog.Reason.AUTHENTICATION_FAILED,-1);return;}}
                else if(!authenticated){authenticated=true;challengePending=false;if(authVariant.isEmpty())authVariant="challenge_free";event("Owner authenticated locally");message=M.bleStatusConnecting();policy();send(Protocol.frame(0x74,null));send(Protocol.frame(0x70,null));refresh(true);poll(generation);}
            }else if(f.cmd==0x31&&challengePending){if(f.error()!=0){failed(M.bleFailedOwnerCheck(),false,ConnectionEventLog.Reason.AUTHENTICATION_FAILED,f.error());return;}int s=generation;handler.postDelayed(()->{if(s==generation)authenticate();},150);}
            else if(authenticated){
                if(f.cmd==0x70&&outstandingStatusReads>0)outstandingStatusReads--;
                // A faster 0x72 read's own reply (late or not) stops the faster power only (FastPowerReads), never the poll.
                if(readPolicy!=null&&!fastPowerOwn)readPolicy.responded(f.cmd,f.error(),f.data.length-1,awake());
                if(discovering)discovery.onFrame(f.cmd,f.error(),f.data.length-1,awake());
                if(findSerialRefused(f))return;
                if(f.cmd==0x74&&f.error()==0&&f.data.length>=2){String received=new String(Arrays.copyOfRange(f.data,1,Math.min(18,f.data.length)),StandardCharsets.US_ASCII).replace("\u0000","").trim();if(!received.matches("[A-Za-z][A-Za-z0-9]{16}")){failed(M.bleFailedUnrecognised(),false,ConnectionEventLog.Reason.IDENTITY_REJECTED,-1);return;}if(!profile.serial.isEmpty()&&!profile.serial.equals(received)){failed(M.bleFailedNotSaved(),false,ConnectionEventLog.Reason.IDENTITY_REJECTED,-1);return;}serial=received;if(state!=State.READY)pendingSerialFrame=f;if(!remember())return;}
                if(statusRead(f)){if(state==State.READY){statusFrame=f;statusMs=now();statusSleptMs=cadence.slept();}else{pendingStatusFrame=f;pendingStatusMs=now();pendingStatusSleptMs=cadence.slept();}if(!remember())return;}
                // connected() also covers the owner handshake. Neither telemetry nor public
                // status/features/motion may expose this account's other scooter during it.
                if(state!=State.READY){fastEarly(f);changed();continue;}
                boolean fed=f.cmd!=0x7a&&f.cmd!=0x63&&fastFrame(f);
                if(fed)feed(f.cmd,f.data,now());if(f.cmd==0x73){sessionFirmware=null;if(commandSession&&!commandFirmware)noteSession();}
                if(statusRead(f)){confirmRecheck();confirmMutation(f);checkStatus(f);}
                if(f.cmd==0x70&&test!=null&&!test.terminal()){boolean sane=statusRead(f);test.onStatus(sane?StatusFields.of(f,now()):StatusFields.NONE,now());stepTest();}
                if(f.cmd==0x90&&f.error()==0&&f.data.length>=9){warning=f.data[1]&255;warningMs=now();}
                // Before the new reading: a sample that went stale since the last report closed the gate too, and this report would refresh it.
                if(f.cmd==0x91||f.cmd==0x92)lookAtHeldChange();
                if((f.cmd==0x91||f.cmd==0x92)&&f.error()==0&&f.data.length>=(f.cmd==0x91?4:5)){driving=f.data[2]&255;speedRaw=(f.data[3]&255)*(f.cmd==0x91?10:1)+(f.cmd==0x92?(f.data[4]&255)<<8:0);motionMs=now();}
                // Motion while a held change is still unsent closes it for good: stopping again before its frame goes out does not reopen it.
                if(f.cmd==0x91||f.cmd==0x92)lookAtHeldChange();
                // A push (0x90, 0x91, 0x92) says the scooter is switched on (ScooterPowerState).
                if(f.error()==0&&power.frame(f.cmd,awake()))pushed();
                // The answer to a read that already timed out comes late: it is that read's, never a newer read's, so it is ignored (#964 review).
                long answered=f.cmd==0x7a&&profile.role==0?pinReads.reply(now(),generation):PinReadHold.Reads.UNASKED;
                // Except the PIN write's own readback (#991 review): after a read that timed out, the write's readback can be taken for that
                // read's late answer, so a change the scooter applied would end not confirmed. One showing the scooter as asked confirms it.
                if(PinReadHold.Reads.ignored(answered,ownPinReadback(f)))continue;
                if(f.cmd==0x7a&&profile.role==0){pinReadPending=false;try{pinState=ScooterCommands.parsePin(f,true);pinStateMs=now();logCommand(CommandLog.Kind.READ,null,"pin",-1,CommandLog.Outcome.ACK,-1,null,null,-1);}
                    catch(Exception e){pinState=null;pinStateMs=0;logCommand(CommandLog.Kind.READ,null,"pin",-1,CommandLog.Outcome.REJECTED,f.error()&255,null,null,-1);pinStateUnavailable();endHeld(PinReadHold.End.READ_FAILED);}
                    if(mutation!=null&&mutation.key.equals("pin")&&mutation.sent&&mutation.ack&&pinReadToken==mutation.token&&ScooterCommands.pinReadbackMatches(f,mutation.target==1,mutation.desiredPin,true)){
                        logMutation(mutation,CommandLog.Outcome.READBACK_SAME,-1,null);finishMutation(M.blePinConfirmed());
                    }
                    // One tap: the change that waited for this read runs every usual check again, now on the fresh state.
                    // A read the scooter refused (an error status) is a failed read: the change ends there, unsent.
                    if(pinStateMs!=0&&pinState!=null&&pinState.status==0){PinReadHold.Change held=pinHold.release(generation,answered);if(held!=null)resumeHeld(held);}
                    else if(pinHold.answeredBy(generation,answered)){if(pinStateMs!=0)pinStateUnavailable();endHeld(PinReadHold.End.READ_FAILED);}
                }
                // Release this scooter's reply ends it here; once released the link is closed, so later frames are not read.
                if(releasing(mutation)&&mutation.sent&&f.cmd==mutation.cmd){if(releaseReply(f))return;changed();continue;}
                boolean guidedReply=mutation!=null&&mutation.sent&&f.cmd==mutation.cmd&&guided(mutation)&&test!=null;
                if(guidedReply)test.onAck(f.cmd,f.error(),now());
                if(mutation!=null&&mutation.sent&&f.cmd==mutation.cmd){logMutation(mutation,CommandLog.reply(f.error()),f.error()!=0?f.error()&255:-1,null);if(f.error()!=0){String key=mutation.key;clearMutation();result(key,RESULT_REJECTED+f.error()+")");notice(M.bleChangeRejected(),"Change rejected ("+f.error()+")");}else if(mutation.key.equals("clock_sync")){finishMutation(M.bleClockSent(),RESULT_CLOCK_ACCEPTED);}else{mutation.ack=true;int s=generation;long token=mutation.token;String key=mutation.key;handler.postDelayed(()->{if(s==generation&&mutation!=null&&mutation.token==token)for(int cmd:ScooterCommands.followUpReads(key))send(Protocol.frame(cmd,null));},250);}}
                if(guidedReply)stepTest();
            }
            changed();
        }
    }
    private boolean remember(){if(simulating())return true;if(authenticated&&gatt!=null&&!serial.isEmpty()){String address=gatt.getDevice().getAddress();
        // Owner authentication identifies the account, not its scooter. Check both hardware
        // identifiers before changing the live Profile object (save() serializes every profile).
        ScooterProfiles.Profile saved=profiles.hardwareMatch(profile.id,address,serial);
        if(saved!=null){wanted=false;identifying=false;pendingAdvertised=null;pendingAdvertisedMac="";telemetry.clear();
            failed(M.bleFailedOtherSaved(saved.name),false,ConnectionEventLog.Reason.IDENTITY_REJECTED,-1);return false;}
        // A settings read that arrived before the serial is judged again now the transport's model is known.
        if(pendingStatusFrame!=null&&!statusRead(pendingStatusFrame)){pendingStatusFrame=null;pendingStatusMs=0;}
        if(statusMs<=0&&pendingStatusFrame==null)return true;
        boolean changed=!address.equals(profile.mac)||!serial.equals(profile.serial);profile.mac=address;profile.serial=serial;
        // Authenticated, serial verified on this MAC: the advertised model ID becomes evidence (a conflict is kept too; the resolver handles it).
        // Not the fallback bytes when they disagree with the serial (FindNearby.captureModelId): those are the name.
        boolean captured=pendingAdvertised!=null&&address.equals(pendingAdvertisedMac)&&serial.equals(profile.serial)&&FindNearby.captureModelId(pendingAdvertised.pid,pendingAdvertised.marker,serial);
        if(captured){profile.advertisedPid=pendingAdvertised.pid;profile.advertisedPidWall=System.currentTimeMillis();pendingAdvertised=null;pendingAdvertisedMac="";changed=true;event("Model ID captured");}
        // Refused (the name's letters, not a model ID): it goes, so nothing on this link reads the model from it.
        else if(pendingAdvertised!=null&&address.equals(pendingAdvertisedMac)){pendingAdvertised=null;pendingAdvertisedMac="";}
        // Volt's old default "My UT5 MAX" on another identified model was never the owner's choice.
        DeviceDescriptor named=profile.savedDescriptor();
        if(!profile.nameDefault&&ScooterProfiles.LEGACY_NAME.equals(profile.name)&&named.pidSource()!=DeviceDescriptor.PidSource.NONE
                &&!ModelRegistry.ut5Max(named)&&!ModelRegistry.resolve(named).conflict){profile.nameDefault=true;changed=true;}
        if(profile.nameDefault){String name=ModelRegistry.modelName(named);if(name.isEmpty())name="NAVEE scooter";if(!name.equals(profile.name)){profile.name=name;changed=true;}}
        if(changed||now()-savedProfileMs>60000||profile.lastConnected==0){profile.lastConnected=System.currentTimeMillis();profiles.update(profile);savedProfileMs=now();}
        if(pendingStatusFrame!=null){statusFrame=pendingStatusFrame;statusMs=pendingStatusMs;statusSleptMs=pendingStatusSleptMs;pendingStatusFrame=null;pendingStatusMs=0;}
        boolean justReady=state!=State.READY;recoverableConnectionLoss=false;state=State.READY;fastSpeedModel();
        if(justReady){
            power.start(awake());
            // Publish only the two verified handshake responses. Other early reads and pushes
            // were discarded; request fresh model-appropriate readings for this bound scooter.
            feed(0x70,statusFrame.data,statusMs);
            if(pendingSerialFrame!=null){telemetry.accept(0x74,pendingSerialFrame.data,now());pendingSerialFrame=null;}
            recordDiagnostic(ConnectionEventLog.Reason.AUTHENTICATED_READY,0);int session=generation;
            handler.post(()->{if(session==generation&&state==State.READY&&authenticated&&gatt!=null)refresh(true);});
        }
        if(justReady)timeouts.connected();
        // A find connection's serial matched (findSerialRefused let it through): the address saved just now is the new one.
        if(justReady&&finding())foundAtNewAddress();
        retries=0;if(mutation==null)message=M.bleStatusConnected();if(identifying){identifying=false;notice(captured?M.bleModelIdCaptured():M.bleModelIdNotCaptured());}}return true;}
    /** A verified frame into telemetry; a settings read first learns whether its byte 1 is this model's acceleration setting. */
    private void feed(int cmd,byte[] data,long ms){
        if(cmd==0x70)telemetry.settingsByteIsAcceleration(ModelRegistry.settingsByteIsAcceleration(descriptor()));
        telemetry.accept(cmd,data,ms);
    }
    public void refresh(boolean full){if(simulating()){tickSimulation();changed();return;}if(!workAllowed()||!authenticated)return;
        // UT5 MAX: today's bundle, or 0x70 + 0x72 + 0x79. A running check sends its own reads, so only the core status read joins it.
        if(discovering||testing()){send(Protocol.frame(0x70,null));return;}
        ReadPolicy policy=policy();if(full){for(int cmd:policy.afterAuth())send(Protocol.frame(cmd,null));return;}
        send(Protocol.frame(0x70,null));for(int cmd:policy.periodicBattery())send(Protocol.frame(cmd,null));}
    /** This session's read policy, following the model as it becomes known (no identity yet keeps today's arrays). */
    private ReadPolicy policy(){
        DeviceDescriptor d=descriptor();boolean identified=d.pidSource()!=DeviceDescriptor.PidSource.NONE;ModelRegistry.Layer layer=ModelRegistry.resolve(d).layer;
        if(readPolicy==null)readPolicy=identified?ReadPolicy.forLayer(layer):ReadPolicy.legacy();else readPolicy.layer(layer,identified);
        return readPolicy;
    }
    /** No frame, or no status, for longer than the cadence allows, in awake time (StatusCadence.Chain.silent). */
    private boolean silentLink(){return cadence.silent(lastFrameMs,frameSleptMs)||cadence.silent(statusMs,statusSleptMs);}
    /** Ends a silent link (READ_TIMEOUT, as the poll always has); true when it did. The poll and every cadence switch ask. */
    private boolean lostToSilence(){if(!silentLink())return false;failed(M.bleFailedSignalLost(),true,ConnectionEventLog.Reason.READ_TIMEOUT,-1);return true;}
    /** Starts this session's poll chain (StatusCadence.Chain), replacing any other. */
    private void poll(int session){if(simulating())return;cadence.start(()->pollTick(session));}
    /**
     * One status poll; silence is judged on the cadence the link has been on, in awake time (StatusCadence.Chain.silent).
     * The battery reads join the poll at the poll interval in sight, every 2 s recording, and with every 15 s poll out of
     * sight. In sight, recording or with a battery watch: ReadPolicy.periodicBattery, exactly as before. Out of sight
     * otherwise, only so the connected notice's level stays current (owner, 2026-11-12): ReadPolicy.noticeBattery (the
     * same reads, once 0x72 has answered, so the direction read signs the current it brings), sent quietly, so their
     * silence can never switch a read off for the rest of the connection (#418). Only on a link that is up, never with a
     * wake lock of its own: a phone asleep reads again at the first poll after waking.
     */
    private void pollTick(int session){if(simulating()||!workAllowed()||session!=generation||!authenticated||gatt==null)return;if(lostToSilence())return;observePower();if(readPolicy!=null)readPolicy.tick(awake());if(testing())stepTest();send(Protocol.frame(0x70,null));int interval=context.getSharedPreferences("app_settings",Context.MODE_PRIVATE).getInt("poll_interval_ms",2000);interval=Math.max(2000,Math.min(10000,interval));if(!discovering&&!testing()&&now()-lastBatteryPollMs>=(recording?2000:interval)){if(visible||recording||batteryWatch())for(int cmd:policy().periodicBattery())send(Protocol.frame(cmd,null));else for(int cmd:policy().noticeBattery())sendQuietly(Protocol.frame(cmd,null));lastBatteryPollMs=now();}changed();cadence.next();}
    /** Every write's admission: the resolver decision for this request, on this session's fresh state. */
    private CapabilityResolver.Decision check(MutationGate.Request r){return duringDiscovery(MutationGate.check(r,descriptor(),status(),runtime(r.feature)));}
    private boolean gate(MutationGate.Request r){CapabilityResolver.Decision d=check(r);if(d.available())return true;refused(r,d);return false;}
    /** Refusal notice; the UT5 MAX keeps its existing wording. */
    private void refused(MutationGate.Request r,CapabilityResolver.Decision d){
        logCommand(r,CommandLog.Outcome.REFUSED,-1,d.reason,null,-1);
        boolean ut5=d.layer==ModelRegistry.Layer.UT5_MAX;
        if(r.kind==MutationGate.Kind.SET&&r.feature.equals("lock")&&r.value==0&&(d.reason==CapabilityResolver.Reason.NOT_CONNECTED||d.reason==CapabilityResolver.Reason.BUSY||d.reason==CapabilityResolver.Reason.STATUS_STALE)){notice(M.bleWaitFreshConnection());return;}
        switch(d.reason){
            case NOT_CONNECTED: notice(M.bleStatusNotConnected());return;
            case BUSY: notice(M.bleWaitCurrentChange());return;
            case WARNING_ACTIVE: notice(M.bleResolveWarning(warning));return;
            case MOVING: notice(M.bleStopScooterFirst());return;
            // Before a motion report (or switched off): never "stop first" (CapabilityResolver.noMotionNotice).
            case NO_MOTION_REPORT: notice(CapabilityResolver.noMotionNotice(d,ut5));return;
            case OWNER_ONLY: if(ut5&&d.feature.equals("pin")){notice(M.blePinOwnerOnly());return;}break;
            case NEEDS_BOND: if(ut5){notice(M.bleNeedsBond());return;}break;
            case NEEDS_PIN: if(ut5){notice(M.bleNeedsPin());return;}break;
            case FIELD_ABSENT: if(ut5){notice(M.bleNotAvailableNow());return;}break;
            case MODEL_EXCLUDED: if(ut5){notice(M.bleOutsideDomain());return;}break;
            default: break;
        }
        notice(d.reasonMessage());
    }
    public boolean set(String key,int value){return set(key,value,MutationGate.Origin.USER);}
    /** origin AUTOMATIC_RANGE_FOLLOW is admitted only on the UT5 MAX layer. */
    public boolean set(String key,int value,MutationGate.Origin origin){return set(key,value,origin,false,null);}
    /** A schedule transaction must transmit even when reboot readback incorrectly says already off. */
    public void setChargeSchedule(boolean enabled,Consumer<Boolean> completion){
        set("timed_charging",enabled?1:0,MutationGate.Origin.USER,true,completion);
    }
    /**
     * Keep the scooter on while charging (KeepOnCharging): the lock duration only, under its own origin (MutationGate
     * admits nothing else for it), through the rider's own command path; completion is true only once the scooter confirms.
     */
    public void setKeepOn(int value,Consumer<Boolean> completion){
        set(KeepOnCharging.FEATURE,value,MutationGate.Origin.AUTOMATIC_KEEP_ON,false,completion);
    }
    /** Run when a link closes (Volt's own close or a loss) under a keep-on write, before that write's completion. */
    private Runnable keepOnCut;
    public void onKeepOnCut(Runnable listener){keepOnCut=listener;}
    /** Told the key of every rider's change admitted here (origin USER), sent or already set: KeepOnCharging lets the rider win. */
    private java.util.function.Consumer<String> userChange;
    public void onUserChange(java.util.function.Consumer<String> listener){userChange=listener;}
    private void userChanged(MutationGate.Origin origin,String key){if(origin==MutationGate.Origin.USER&&userChange!=null)userChange.accept(key);}
    /**
     * Holds the change set() just accepted to a condition until its frame actually goes out. Accepted while stopped, riding
     * mode's unlock must not go out once moving, but a read still in flight can leave it queued: the check at the radio
     * boundary lets a USER unlock through while moving, on purpose for Home's recovery. A change that went out, or any other
     * mutation, is left alone. Every motion report looks at the condition, so once motion closes it a later stop can't reopen
     * it before the frame goes out. closed runs if the condition is what cancels it, before the refusal's notice redraws anything.
     */
    public void holdUnsent(String key,java.util.function.BooleanSupplier condition,Runnable closed){if(mutation!=null&&!mutation.sent&&mutation.key.equals(key)){mutation.sendCondition=new LatchedCondition(condition);mutation.conditionClosed=closed;}}
    private boolean completed(Consumer<Boolean> completion,boolean success){if(completion!=null)handler.post(()->completion.accept(success));return success;}
    private boolean set(String key,int value,MutationGate.Origin origin,boolean force,Consumer<Boolean> completion){return set(key,value,origin,force,completion,false);}
    /** resumed: the proximity change a fresh PIN read released (PinReadHold), run through every check again. */
    private boolean set(String key,int value,MutationGate.Origin origin,boolean force,Consumer<Boolean> completion,boolean resumed){ScooterCommands.Feature f=ScooterCommands.find(key);
        if(discovering&&key.equals("lock")&&origin==MutationGate.Origin.USER)stopDiscovery();
        MutationGate.Request request=new MutationGate.Request(key.equals("proximity_key")?MutationGate.Kind.PROXIMITY:MutationGate.Kind.SET,key,value,origin);
        if(simulating()){
            if(simulation==null||!ready()){notice(M.bleConnectSimulatedFirst());return completed(completion,false);}
            CapabilityResolver.Decision d=check(request);if(!d.available()){logCommand(request,CommandLog.Outcome.REFUSED,-1,d.reason,null,-1);notice(d.reasonMessage());return completed(completion,false);}
            userChanged(origin,key);
            if(SimulatedConfirmation.delayMs()!=0)return slowSimulated(request,d.variant,value,completion);
            try{Integer before=featureValue(key);simulation.set(key,value,d.variant);if(origin==MutationGate.Origin.EXPERIMENTAL&&before!=null)experimentBaselines.putIfAbsent(key,before);updateSimulation();
                logCommand(request,CommandLog.Outcome.READBACK_SAME,-1,null,featureValue(key),0);quiet();return completed(completion,true);}
            catch(IllegalArgumentException invalid){notice(refusal(invalid));return completed(completion,false);}
        }
        boolean proximity=request.kind==MutationGate.Kind.PROXIMITY;
        if(proximity&&!resumed&&whileHeld(request))return completed(completion,false);
        CapabilityResolver.Decision d=check(request);
        // Proximity: a stale PIN state is refreshed first (below), as before; every other refusal stops here.
        boolean pinWait=proximity&&value==1&&(d.reason==CapabilityResolver.Reason.NEEDS_PIN||d.reason==CapabilityResolver.Reason.NEEDS_BOND);
        if(!d.available()&&!pinWait){refused(request,d);return completed(completion,false);}
        userChanged(origin,key);
        Integer current=featureValue(key);if(!force&&current!=null&&current==value){alreadySet(f.label());return completed(completion,true);}
        try{
            byte[] bytes;
            if(proximity){PinReadHold.Tap tap=pinHold.tap(key,ProximityFollowUp.pinReadFirst(value,pinFresh()&&!pinReadPending),resumed);if(tap==PinReadHold.Tap.HOLD){holdForRead(request,completion);return false;}if(tap!=PinReadHold.Tap.NOW){pinReadMissing();return completed(completion,false);}if(!d.available()){refused(request,d);return completed(completion,false);}boolean bonded=gatt.getDevice().getBondState()==BluetoothDevice.BOND_BONDED;bytes=ScooterCommands.setProximity(value==1,profile.role==0,bonded,pinState);}
            else if(d.variant.decode==FeatureVariant.Decode.UT5_FEATURE)bytes=ScooterCommands.set(key,value,statusFrame);
            else bytes=d.variant.encode(value);
            return begin(request,d.variant,value,bytes,null,completion);
        }catch(IllegalArgumentException e){notice(refusal(e));return completed(completion,false);}}
    /**
     * Emulator validations only (SimulatedConfirmation): the simulator's change waits as a pending write, as a real
     * scooter's unconfirmed one does, then applies; or, set never to confirm, ends unconfirmed after the real confirmation
     * window with the old value kept. A disconnect or the simulator turning off in between drops it (clearMutation).
     */
    private boolean slowSimulated(MutationGate.Request request,FeatureVariant variant,int value,Consumer<Boolean> completion){
        String key=request.feature;long delay=SimulatedConfirmation.delayMs();
        Mutation pending=new Mutation(key,0,value,++mutationSequence);pending.request=request;pending.variant=variant;pending.completion=completion;pending.sent=true;pending.sentMs=now();
        mutation=pending;changed();
        handler.postDelayed(()->{
            if(mutation!=pending||simulation==null||state!=State.READY)return;
            if(delay==SimulatedConfirmation.NEVER){logMutation(pending,CommandLog.Outcome.TIMEOUT,-1,null);result(key,RESULT_NOT_CONFIRMED);clearMutation();changed();return;}
            // As the simulator's immediate change does, once the wait is over.
            try{Integer before=featureValue(key);simulation.set(key,value,variant);if(request.origin==MutationGate.Origin.EXPERIMENTAL&&before!=null)experimentBaselines.putIfAbsent(key,before);updateSimulation();
                logCommand(request,CommandLog.Outcome.READBACK_SAME,-1,null,featureValue(key),delay);
                Consumer<Boolean> done=pending.completion;pending.completion=null;clearMutation();quiet();completed(done,true);}
            catch(IllegalArgumentException invalid){clearMutation();notice(refusal(invalid));}
        },delay==SimulatedConfirmation.NEVER?SimulatedConfirmation.TIMEOUT_MS:delay);
        return true;
    }
    public void setChargeStart(long seconds,int offset){setChargeStart(seconds,offset,null);}
    public void setChargeStart(long seconds,int offset,Consumer<Boolean> completion){setChargeStart(seconds,offset,completion,null);}
    /**
     * sent runs once, at the moment the frame is handed to Bluetooth (the change's own sent flag; in the simulator, once it
     * applied), before completion; never for a change refused at the gate or dropped from the queue unsent.
     */
    public void setChargeStart(long seconds,int offset,Consumer<Boolean> completion,Runnable sent){MutationGate.Request request=new MutationGate.Request(MutationGate.Kind.CHARGE_START,"charge_start",0,MutationGate.Origin.USER);
        if(simulating()){
            if(simulation==null||!ready()){notice(M.bleConnectSimulatedFirst());completed(completion,false);return;}
            CapabilityResolver.Decision d=check(request);if(!d.available()){logCommand(request,CommandLog.Outcome.REFUSED,-1,d.reason,null,-1);notice(d.reasonMessage());completed(completion,false);return;}
            if(!ModelRegistry.chargeStartAllowed(d.layer,seconds,offset,System.currentTimeMillis()/1000)){notice(WHOLE_HOUR);completed(completion,false);return;}
            try{simulation.setChargeStart(seconds,offset);if(sent!=null)sent.run();updateSimulation();logCommand(commandKind(request),request.origin,request.feature,request.value,CommandLog.Outcome.READBACK_SAME,-1,null,null,0,seconds+offset,offset);quiet();completed(completion,true);}catch(IllegalArgumentException invalid){notice(refusal(invalid));completed(completion,false);}return;
        }
        CapabilityResolver.Decision d=check(request);if(!d.available()){refused(request,d);completed(completion,false);return;}
        // Off the UT5 MAX, a whole local hour within 48 hours (the official app's picker); the UT5 MAX keeps any minute.
        if(!ModelRegistry.chargeStartAllowed(d.layer,seconds,offset,System.currentTimeMillis()/1000)){notice(WHOLE_HOUR);completed(completion,false);return;}
        try{nextLogTime=seconds+offset;nextLogOffset=offset;begin(request,null,0,ScooterCommands.setChargeStart(seconds,offset),seconds+offset,completion,sent);}catch(IllegalArgumentException e){nextLogTime=null;nextLogOffset=null;notice(refusal(e));completed(completion,false);}}
    static final String WHOLE_HOUR="Choose a whole hour within 48 hours";
    public void syncClock(){syncClock(null);}
    public void syncClock(Consumer<Boolean> completion){MutationGate.Request request=new MutationGate.Request(MutationGate.Kind.CLOCK,"clock_sync",0,MutationGate.Origin.USER);
        if(simulating()){if(!ready()){notice(M.bleConnectSimulatedFirst());completed(completion,false);return;}CapabilityResolver.Decision d=check(request);if(!d.available()){logCommand(request,CommandLog.Outcome.REFUSED,-1,d.reason,null,-1);notice(d.reasonMessage());completed(completion,false);return;}long now=System.currentTimeMillis();int nowOffset=TimeZone.getDefault().getOffset(now)/1000;logCommand(commandKind(request),request.origin,request.feature,request.value,CommandLog.Outcome.ACK,-1,null,null,0,now/1000+nowOffset,nowOffset);quiet();completed(completion,true);return;}
        if(!gate(request)){completed(completion,false);return;}long wall=System.currentTimeMillis();int offset=TimeZone.getDefault().getOffset(wall)/1000;nextLogTime=wall/1000+offset;nextLogOffset=offset;begin(request,null,0,ScooterCommands.setClock(wall/1000,offset),null,completion);}
    public void readPin(){requestPinRead();}
    /** Asks the scooter for its PIN state; false when no read was asked for (refused, one already on its way, a change in flight). */
    private boolean requestPinRead(){if(simulating()){simulationUnavailable("Handlebar PIN access");return false;}
        CapabilityResolver.Decision d=check(new MutationGate.Request(MutationGate.Kind.PIN_READ,"pin",0,MutationGate.Origin.USER));
        if(!d.available()){if(d.reason==CapabilityResolver.Reason.NOT_CONNECTED||d.reason==CapabilityResolver.Reason.OWNER_ONLY)notice(M.blePinConnectOwner());else if(d.reason!=CapabilityResolver.Reason.BUSY)notice(d.reasonMessage());return false;}
        if(pinReadPending||mutation!=null)return false;send(ScooterCommands.readPin(true));return true;}
    public void setPin(String digits){if(simulating()){simulationUnavailable("Handlebar PIN changes");return;}MutationGate.Request request=new MutationGate.Request(MutationGate.Kind.PIN_SET,"pin",1,MutationGate.Origin.USER);if(!gate(request)||pinReadPending)return;try{if(begin(request,null,1,ScooterCommands.setPin(digits,true),null))mutation.desiredPin=digits.toCharArray();}catch(Exception e){notice(e.getMessage());}}
    public void enablePin(boolean enabled){enablePin(enabled,false);}
    /**
     * Handlebar PIN on or off. It needs a PIN read from the last 10 s; with an older one (or a read on its way) the change
     * waits for Volt's own read (PinReadHold) and, once that read is back fresh, comes here again with resumed and runs
     * every check below on the fresh state. A stale read is never trusted and never sent on.
     */
    private void enablePin(boolean enabled,boolean resumed){if(simulating()){simulationUnavailable("Handlebar PIN changes");return;}int value=enabled?1:0;MutationGate.Request request=new MutationGate.Request(MutationGate.Kind.PIN_ENABLE,"pin",value,MutationGate.Origin.USER);
        if(!resumed&&whileHeld(request))return;
        if(!gate(request))return;
        if(!enabled&&Integer.valueOf(1).equals(featureValue("proximity_key"))){notice(M.blePinProximityFirst());return;}
        PinReadHold.Tap tap=pinHold.tap(request.feature,!pinFresh()||pinReadPending,resumed);
        if(tap==PinReadHold.Tap.HOLD){holdForRead(request,null);return;}
        if(tap!=PinReadHold.Tap.NOW){pinReadMissing();return;}
        // The fresh read already shows it as asked: nothing to send.
        // Already off says off (#964 review): "already set" reads as the PIN being on.
        if(!enabled&&PinReadHold.pinAlreadyInPlace(pinState,value)){notice(M.blePinAlreadyOff());return;}
        if(PinReadHold.pinAlreadyInPlace(pinState,value)){alreadySet(ScooterCommands.find("pin").label());return;}
        try{begin(request,null,value,ScooterCommands.enablePin(enabled,true,pinState!=null&&pinState.status==0&&pinState.configured),null);}catch(Exception e){notice(e.getMessage());}}
    /**
     * A tap on the PIN or proximity switch while a change waits for its PIN read: the same switch again drops it (nothing
     * is sent; it says so), the other switch waits as for any change in flight. True when the tap ends here.
     */
    private boolean whileHeld(MutationGate.Request request){
        PinReadHold.Tap tap=pinHold.key()==null?PinReadHold.Tap.NOW:pinHold.tap(request.feature,true,false);
        if(tap==PinReadHold.Tap.CANCEL){endHeld(PinReadHold.End.SECOND_TAP);return true;}
        if(tap==PinReadHold.Tap.WAIT){refused(request,CapabilityResolver.withReason(check(request),CapabilityResolver.Reason.BUSY));return true;}
        return false;
    }
    /** Remembers the change and reads the PIN state (a read on its way counts); shows it as pending meanwhile. */
    private void holdForRead(MutationGate.Request request,Consumer<Boolean> completion){
        heldOutcome=null;
        // The read it waits for: the one on its way, else the next one sent (a late answer to an earlier read never releases it).
        boolean reading=pinReadPending;PinReadHold.Change held=pinHold.hold(request.feature,request.value,request.origin,generation,now(),reading?pinReadSequence:pinReadSequence+1,completion);
        if(!reading&&!requestPinRead()){pinHold.drop();completed(completion,false);return;}
        // A send that failed on the spot closed the link, and the close dropped the change: its notice stays.
        if(!pinHold.waiting(held.token))return;
        event("Reading the PIN state before the change");message=applying(request.feature);changed();heldBackstop(held.token);
    }
    /** Ends a wait whose read never went out or never ended; a read on its way has its own 4.5 s answer window first. */
    private void heldBackstop(long token){handler.postDelayed(()->{if(!pinHold.waiting(token))return;if(pinReadPending){heldBackstop(token);return;}PinReadHold.Change c=pinHold.expire(token);if(c!=null){pinReadMissing();heldOutcome=message;completed(c.completion,false);}},PinReadHold.EXPIRY_MS);}
    /** The change a fresh read released: the same entry point as the tap, with every check run again. */
    private void resumeHeld(PinReadHold.Change held){
        CharSequence before=message;
        if(held.key.equals("pin"))enablePin(held.value==1,true);
        else set(held.key,held.value,held.origin,false,held.completion,true);
        // Not sent after all (refused on the fresh state, or already in place): Security says why, as the tap would have.
        if(mutation==null&&message!=null&&message!=before)heldOutcome=message;
    }
    /** A wait ends with nothing sent. A second tap says so; a failed or missing read has already said so; a closed link or page is quiet. */
    private void endHeld(PinReadHold.End why){
        PinReadHold.Change held=pinHold.drop();if(held==null)return;
        event("PIN-read wait ended, nothing sent: "+why.name().toLowerCase(Locale.ROOT));
        if(why==PinReadHold.End.SECOND_TAP){result(held.key,RESULT_CANCELLED);notice(displayResult(held.key));}
        // A read that timed out or failed has just said so (pinReadMissing, pinStateUnavailable): Security shows it once.
        if(why==PinReadHold.End.READ_TIMED_OUT||why==PinReadHold.End.READ_FAILED)heldOutcome=message;
        completed(held.completion,false);
    }
    private void pinReadMissing(){notice(M.blePinStatusMissing());}
    private void pinStateUnavailable(){notice(M.blePinStateUnavailable());}
    private void alreadySet(CharSequence label){notice(M.bleAlreadySet(label));}
    // ---- Release this scooter (OwnerRelease) -------------------------------------------------

    /** Whether Release this scooter may be sent now (MutationGate's RELEASE rule, CapabilityResolver.decideRelease). Read-only. */
    public CapabilityResolver.Decision releaseDecision(){return check(releaseRequest());}
    private static MutationGate.Request releaseRequest(){return new MutationGate.Request(MutationGate.Kind.RELEASE,OwnerRelease.KEY,1,MutationGate.Origin.USER);}
    /** The running release's synchronous step on success (ScooterService forgets the profile there) and its outcome; null otherwise. */
    private Runnable releaseHook;private Consumer<OwnerRelease.Outcome> releaseDone;
    private static boolean releasing(Mutation m){return m!=null&&m.request!=null&&m.request.kind==MutationGate.Kind.RELEASE;}
    /**
     * Sends Release this scooter (0x50 1) to the connected owner scooter of profileId as one admitted mutation: gated like
     * every write, rechecked at the radio boundary (moving while queued cancels it), and confirmed only by the scooter's
     * own 0x50 reply. Status 0: the link is closed (no reconnect stays pending), then released runs at once, before
     * anything can connect with the owner key the scooter no longer knows, then done gets RELEASED. Any other ending
     * (another status, no reply within the confirmation window, the link closing first, a refusal) leaves the profile to
     * the caller and done gets that outcome. done runs on the main thread; false when nothing was queued.
     */
    public boolean releaseOwner(String profileId,Runnable released,Consumer<OwnerRelease.Outcome> done){
        Consumer<OwnerRelease.Outcome> report=done==null?outcome->{}:done;
        MutationGate.Request request=releaseRequest();
        if(!gate(request)){handler.post(()->report.accept(OwnerRelease.Outcome.NOT_SENT));return false;}
        // The gate judged the connected profile; this must be the scooter the owner chose to release.
        if(simulating()||profile==null||profileId==null||!profileId.equals(profile.id)||!OwnerRelease.offered(profile.role)){
            notice(M.bleStatusNotConnected());handler.post(()->report.accept(OwnerRelease.Outcome.NOT_SENT));return false;}
        Mutation pending=new Mutation(OwnerRelease.KEY,OwnerRelease.CMD,1,++mutationSequence);
        pending.bytes=Protocol.ownerRelease();pending.request=request;
        pending.completion=ok->report.accept(ok?OwnerRelease.Outcome.RELEASED:OwnerRelease.unanswered(pending.sent));
        // Once Bluetooth takes the frame the release keeps its own confirmation window: a new token retires the generic
        // change timeout (which reads the ScooterCommands catalogue, where the release has no row), and releaseTimeout
        // runs after the same 6.5 seconds instead.
        pending.sentHook=()->{if(mutation!=pending)return;long token=++mutationSequence;pending.token=token;int session=generation;
            handler.postDelayed(()->{if(session==generation&&mutation==pending&&pending.token==token)releaseTimeout();},6500);};
        mutation=pending;releaseHook=released;releaseDone=report;
        message=M.bleStatusReleasing();changed();send(pending.bytes);
        return mutation==pending;
    }
    /** The scooter's 0x50 reply to the pending release; true when it released and the link is closed. */
    private boolean releaseReply(Protocol.Frame f){
        Mutation m=mutation;int status=f.error();
        logMutation(m,CommandLog.reply(status),status!=0?status&255:-1,null);
        OwnerRelease.Outcome outcome=OwnerRelease.reply(status);
        Runnable forget=releaseHook;Consumer<OwnerRelease.Outcome> report=releaseDone;releaseHook=null;releaseDone=null;
        m.completion=null;clearMutation();
        if(!OwnerRelease.forgetsProfile(outcome)){
            notice(M.bleChangeRejected());
            if(report!=null)handler.post(()->report.accept(outcome));
            return false;
        }
        // A fresh scooter takes the first owner key it hears: end the link and drop any pending reconnect first, then
        // forget the profile, so nothing reconnects with it and claims the scooter again.
        disconnect();
        if(forget!=null)forget.run();
        if(report!=null)handler.post(()->report.accept(outcome));
        return true;
    }
    /**
     * No reply within the confirmation window: logged as a timeout, and the link drops as for any unconfirmed change,
     * but with no reconnect: the scooter may have forgotten its owner (ReleaseHolds).
     */
    private void releaseTimeout(){
        Mutation m=mutation;releaseHook=null;releaseDone=null;
        logMutation(m,CommandLog.Outcome.TIMEOUT,-1,null);
        if(profile!=null)releaseHolds().ended(profile.id,releaseSent(m));
        clearMutation();
        failed(M.bleFailedNotConfirmed(),true,ConnectionEventLog.Reason.COMMAND_CONFIRMATION_TIMEOUT,-1);
    }
    /**
     * The link ended while a release was in flight: when the scooter ended it within OwnerRelease.QUICK_DROP_MS of the
     * send (OwnerRelease.afterDrop), Volt does what a status-0 reply does: no reconnect stays pending, released runs
     * before anything could reconnect, then done gets RELEASED. True when that happened; otherwise the drop goes on to
     * failed() or suspend(), and close() holds the scooter's reconnects.
     */
    private boolean releaseQuickDrop(int code){
        Mutation m=mutation;
        if(!releaseSent(m)||!releasing(m))return false;
        if(OwnerRelease.afterDrop(m.sent,true,bluetoothEnabled(),code,m.sentMs,now())!=OwnerRelease.Outcome.RELEASED)return false;
        recordDiagnostic(ConnectionEventLog.Reason.NATIVE_DISCONNECT,code);
        logMutation(m,CommandLog.closed(true,m.ack),-1,null);
        Runnable forget=releaseHook;Consumer<OwnerRelease.Outcome> report=releaseDone;releaseHook=null;releaseDone=null;
        m.completion=null;clearMutation();
        // As releaseReply: end the link and drop every pending callback (the confirmation timer, any retry) first, then
        // forget the profile, so nothing reconnects with it and claims the scooter again.
        disconnect();
        if(forget!=null)forget.run();
        if(report!=null)handler.post(()->report.accept(OwnerRelease.Outcome.RELEASED));
        return true;
    }
    /**
     * Profiles whose release went out unconfirmed (OwnerRelease.holds): no connection reaches them until the owner
     * chooses Remove from Volt or Reconnect. Kept on disk (ReleaseHolds, a namespace no backup reads), loaded on first
     * use, so a fresh process or service holds them too: auto-connect, Bluetooth on, recording and charge reconnects,
     * background connection and failed()'s retry all reach heldBack or retries before connecting.
     */
    private ReleaseHolds releaseHolds;
    /** Automatic reconnects paused after a ride ended with its scooter switched off or gone (in this process only). */
    private final OffReconnectHold offHold=new OffReconnectHold();
    private ReleaseHolds releaseHolds(){
        if(releaseHolds==null){SharedPreferences saved=context.getSharedPreferences(ReleaseHolds.PREFERENCES,Context.MODE_PRIVATE);
            releaseHolds=new ReleaseHolds(saved.getStringSet(ReleaseHolds.HELD,null),saved.getStringSet(ReleaseHolds.OWED,null),
                    (held,owed)->saved.edit().putStringSet(ReleaseHolds.HELD,held).putStringSet(ReleaseHolds.OWED,owed).commit());}
        return releaseHolds;
    }
    /** Whether Volt holds its connections to this profile after an unconfirmed release. */
    public boolean releaseHeld(String profileId){return releaseHolds().held(profileId);}
    /** A held profile whose question the owner hasn't answered yet (closed the sheet or picked an action), or null. */
    public String releaseAsk(){List<String> ids=new ArrayList<>();for(ScooterProfiles.Profile p:profiles.all())ids.add(p.id);return releaseHolds().owed(ids);}
    /** The owner closed this profile's sheet or picked an action: the hold stays, the question is answered. */
    public void releaseAsked(String profileId){releaseHolds().asked(profileId);}
    /** The owner chose Reconnect, or the profile is gone (Forget, a confirmed release): Volt may connect to it again. */
    public void endReleaseHold(String profileId){releaseHolds().end(profileId);}
    /** Holds a profile as a release sent and not confirmed does (no automatic reconnect, its question owed). */
    public void holdRelease(String profileId){releaseHolds().ended(profileId,true);}
    /** A connection to a held profile is refused here, saying why; the explicit Connect paths ask first (MainActivity). */
    private boolean heldBack(ScooterProfiles.Profile p){if(!releaseHeld(p.id))return false;notice(M.bleReleaseHeld());return true;}
    // ---- Compatibility check (read-only) ------------------------------------------------------

    /**
     * Starts the read-only compatibility check from the owner's explicit tap. It sends only the
     * known reads in DiscoveryCoordinator.ORDER; while it runs every write except a user lock change
     * is refused, the battery poll pauses and range follow waits. Authentication is unchanged.
     */
    public void startDiscovery(){
        if(discovering)return;
        if(testing()){notice(M.bleFinishGuidedTest());return;}
        if(simulating()){if(simulation==null||!ready()){notice(M.bleConnectSimulatedFirst());return;}}
        else{
            if(!ready()){notice(M.bleConnectFirst());return;}
            if(recording){notice(M.bleStopRecordingFirst());return;}
            if(mutation!=null||pinReadPending){notice(M.bleWaitCurrentChange());return;}
        }
        clearDiscovery();ScooterProfiles.Profile p=profile();
        discovery=new DiscoveryCoordinator(awake(),ModelRegistry.ut5Max(transportDescriptor()));discovering=true;discoveryProfileId=p==null?"":p.id;
        event("Compatibility check started");message=M.bleStatusCheckingCompatibility();changed();
        final int session=generation;
        handler.post(new Runnable(){@Override public void run(){discoveryTick(session,this);}});
    }
    /** Owner Stop (or a lock change): pending reads become "Interrupted". */
    public void stopDiscovery(){if(!discovering)return;discovery.interrupt(awake());finishDiscovery();notice(M.bleCheckStopped());}
    public boolean discovering(){return discovering;}
    /** The running or last check for the active scooter this app session, or null. */
    public DiscoveryCoordinator discovery(){ScooterProfiles.Profile p=profile();return discovery!=null&&(p==null?"":p.id).equals(discoveryProfileId)?discovery:null;}
    /** The journal changed since this report was built (an entry of its scooter gained evidence, was added or cleared). */
    public boolean reportOutdated(CompatibilityReport report){
        if(report==null||discoveryProfileId==null)return false;
        return !new HashSet<>(report.included()).equals(new HashSet<>(testJournal.revisions(discoveryProfileId)));
    }
    /** The finished check's sanitized report (fresh report ID per call), or null while running or when there is none. */
    public CompatibilityReport compatibilityReport(String appVersion){
        if(discovering||discovery()==null||discoveryDescriptor==null)return null;
        return new CompatibilityReport.Builder(appVersion,new java.security.SecureRandom()).device(discoveryDescriptor,ModelRegistry.resolve(discoveryDescriptor),discoveryAuth)
            .reads(discovery.reads(),discovery.passive(),discovery.startMs()).fields(discoveryStatus).decisions(discoveryDecisions)
            .tests(discoveryProfileId==null?null:testJournal.all(discoveryProfileId)).build();
    }
    /** The finished check's 0x70 snapshot (presence and values), for the Fields list. */
    public StatusFields discoveryStatus(){return discovery()==null||discoveryStatus==null?StatusFields.NONE:discoveryStatus;}
    public List<CapabilityResolver.Decision> discoveryDecisions(){return discovery()==null||discoveryDecisions==null?Collections.<CapabilityResolver.Decision>emptyList():discoveryDecisions;}
    private void discoveryTick(int session,Runnable self){
        if(!discovering||session!=generation)return;
        long t=awake();
        if(simulating()?!ready():gatt==null||!authenticated){discovery.onDisconnect(t);finishDiscovery();changed();return;}
        Integer cmd=discovery.nextRead(t);
        if(cmd!=null){if(simulating()){if(discovery.transmitted(cmd,t))simulatedReply(cmd,t);}else send(Protocol.frame(cmd,null),discovery);changed();}
        if(discovery.finished(t)){finishDiscovery();notice(discovery.interrupted()?M.bleCheckStopped():M.bleCheckFinished());return;}
        handler.postDelayed(self,100);
    }
    /** Simulator only: synthetic lengths, two silent probes; the report marks itself simulated. */
    private void simulatedReply(int cmd,long t){
        if(discovery.resolved()==0)discovery.onFrame(0x90,0,18,t);
        int length=cmd==0x74?17:cmd==0x70?43:cmd==0x73?40:cmd==0x72?36:cmd==0x76?16:cmd==0x7b?8:cmd==0x79?2:-1;
        if(length>=0)discovery.onFrame(cmd,0,length,t+40);
    }
    /** Snapshot for the report while this session's evidence is still intact. */
    private void finishDiscovery(){
        discovering=false;
        for(Iterator<byte[]> i=queue.iterator();i.hasNext();){byte[] frame=i.next();if(discoveryQueue.get(frame)==discovery){i.remove();discoveryQueue.remove(frame);}}
        discoveryDescriptor=descriptor();discoveryStatus=status();discoveryAuth=simulating()?null:authVariant;
        discoveryDecisions=CapabilityResolver.all(discoveryDescriptor,discoveryStatus,runtime(""));
        // Normal polling stops asking for what the check found silent on every attempt.
        if(readPolicy!=null&&!simulating())for(DiscoveryCoordinator.Read r:discovery.reads())if(r.outcome==DiscoveryCoordinator.Outcome.NO_RESPONSE&&r.attempts>=DiscoveryCoordinator.maxAttempts(r.cls))readPolicy.unanswered(r.cmd);
        event("Compatibility check ended");
    }
    private void clearDiscovery(){if(discovering)return;discovery=null;discoveryProfileId=null;discoveryDescriptor=null;discoveryStatus=null;discoveryDecisions=null;discoveryAuth=null;}
    // ---- Guided setting tests (report-only) ------------------------------------------------------

    /** Service start: unfinished journal entries become outstanding. Nothing is written. */
    public void recoverTests(){int n=GuidedTest.recover(testJournal,System.currentTimeMillis());if(n>0)event("Unfinished guided test found");}
    /** A test is running (preparing, waiting for approval, writing, observing or restoring). */
    public boolean testing(){return test!=null&&!test.terminal();}
    /** The live or just-finished test of the active scooter, or null. */
    public GuidedTest guidedTest(){ScooterProfiles.Profile p=profile();return test!=null&&p!=null&&test.profileId.equals(p.id)?test:null;}
    /**
     * Unresolved tests of the active scooter (they stay until resolved, across restarts and profile
     * switches). The running test's own entry is left out until it ends: it is not unfinished yet.
     */
    public List<TestJournal.Entry> unresolvedTests(){
        ScooterProfiles.Profile p=profile();if(p==null)return Collections.<TestJournal.Entry>emptyList();
        List<TestJournal.Entry> out=testJournal.unresolved(p.id);
        for(int i=out.size()-1;i>=0;i--)if(liveTest(out.get(i).testId))out.remove(i);
        return out;
    }
    /**
     * An unfinished test of the active scooter whose write may have been sent still has its original value to write back,
     * or may have once reviewed (ChargeAutoRecordPolicy.testHolds: every review but ALREADY_RESTORED). A charge recording
     * would refuse that write (CapabilityResolver, RECORDING), so Record charges automatically waits for it. Never writes.
     */
    public boolean restoreOutstanding(){
        for(TestJournal.Entry e:unresolvedTests()){GuidedTest.Review r=reviewTest(e.testId);
            if(r!=null&&ChargeAutoRecordPolicy.testHolds(r.state))return true;}
        return false;
    }
    public int unresolvedTestsElsewhere(){ScooterProfiles.Profile p=profile();Set<String> kept=profileIds();int n=0;for(TestJournal.Entry e:testJournal.unresolved())if((p==null||!e.profileId.equals(p.id))&&kept.contains(e.profileId))n++;return n;}
    /** Unresolved tests whose scooter profile was removed: they can only be dismissed. */
    public List<TestJournal.Entry> orphanedTests(){Set<String> kept=profileIds();List<TestJournal.Entry> out=new ArrayList<>();for(TestJournal.Entry e:testJournal.unresolved())if(!kept.contains(e.profileId))out.add(e);return out;}
    private Set<String> profileIds(){Set<String> ids=new HashSet<>();for(ScooterProfiles.Profile p:profiles.all())ids.add(p.id);return ids;}
    private boolean liveTest(String testId){return test!=null&&!test.terminal()&&testId.equals(test.testId());}
    public boolean testRecordsHealthy(){return testJournal.healthy();}
    /** Whether this feature can be tested now (the guided-test rule, not the ordinary decision). */
    public CapabilityResolver.Decision testDecision(String feature){return CapabilityResolver.decideTest(feature,descriptor(),status(),runtime(feature));}
    /** The owner's "Scooter is parked" tick, used only while no motion report has arrived this session. */
    public void setTestParked(boolean parked){testParked=parked;changed();}
    public boolean testParked(){return testParked;}
    /**
     * An Experimental controls try of one value (either group), from the value the owner saw: a guided test that
     * keeps the value. It reads a fresh baseline, journals, writes once through the try rule, reads it back and asks
     * the owner; any interruption leaves it unfinished for review, and nothing is ever written again by itself.
     */
    private boolean startTry(String key,int target){
        if(testing()){notice(M.bleFinishTry());return false;}
        ScooterProfiles.Profile p=profile();if(p==null||!ready()){notice(M.bleConnectFirst());return false;}
        if(!testJournal.healthy()){notice(M.bleTestRecordsUnavailable());return false;}
        if(!unresolvedTests().isEmpty()||!testJournal.canStart()){notice(M.bleReviewTry());return false;}
        CapabilityResolver.Decision d=CapabilityResolver.admitTry(key,target,descriptor(),status(),runtime(key));
        if(!d.available()){logCommand(CommandLog.Kind.TRY,MutationGate.Origin.GUIDED_TEST,key,target,CommandLog.Outcome.REFUSED,-1,d.reason,null,-1);notice(d.reasonMessage());return false;}
        Integer current=d.current();
        if(current==null){notice(M.bleNotAvailableNow());return false;}
        if(current==target){notice(M.bleAlreadySet(ScooterCommands.find(key).label()));return false;}
        String kind=d.experimental()?TestJournal.EXPERIMENTAL:TestJournal.VERIFY;
        try{test=GuidedTest.trial(testJournal,p.id,descriptor(),d.variant,kind,target,current,now(),System.currentTimeMillis(),new java.security.SecureRandom());test.inheritOutstandingReads(outstandingStatusReads);test.observe(this::testOutcome);}
        catch(IllegalArgumentException e){notice(refusal(e));return false;}
        event("Try prepared");message=M.bleReading(ScooterCommands.find(key).inSentence());stepTest();return true;
    }
    /** Set back a kept try in one tap: reopened in the journal, then the earlier value is written and read back. */
    public boolean setBack(String key){
        if(simulating()){Integer before=experimentBaselines.get(key);return before!=null&&set(key,before,MutationGate.Origin.EXPERIMENTAL);}
        if(testing()){notice(M.bleFinishTry());return false;}
        ScooterProfiles.Profile p=profile();if(p==null||!ready()){notice(M.bleConnectFirst());return false;}
        TestJournal.Entry e=testJournal.latestTry(p.id,key);
        if(e==null||!e.resolved||!"kept".equals(e.resolution)){notice(M.bleNothingToSetBack());return false;}
        CapabilityResolver.Decision d=CapabilityResolver.admitTry(key,e.baseline,descriptor(),status(),runtime(key));
        if(!d.available()){logCommand(CommandLog.Kind.RESTORE,MutationGate.Origin.GUIDED_RESTORE,key,e.baseline,CommandLog.Outcome.REFUSED,-1,d.reason,null,-1);notice(d.reasonMessage());return false;}
        try{test=GuidedTest.restoreFrom(testJournal,e,d.variant,descriptor(),status(),now(),System.currentTimeMillis());test.inheritOutstandingReads(outstandingStatusReads);test.observe(this::testOutcome);}
        catch(IOException|IllegalArgumentException failed){notice(M.bleSetBackFailed());return false;}
        event("Set back approved");stepTest();return true;
    }
    /** Clears the active scooter's finished tries (their results and Set back). Unfinished ones stay for review. */
    public int clearTries(){
        ScooterProfiles.Profile p=profile();if(p==null)return 0;
        try{int n=testJournal.clearTries(p.id);changed();return n;}catch(IOException failed){notice(M.bleTestRecordsUnavailable());return 0;}
    }
    /**
     * A report the owner shared or emailed: its tries (and tests) may now be pruned like any other record. Only entries
     * that still read as the report shows them are marked; newer evidence waits for the next report.
     */
    public void markReported(CompatibilityReport report){if(report!=null)markReported(report.included());}
    /** The entry revisions a report included (a written file's, kept through the document picker). */
    public void markReported(List<String> revisions){
        if(revisions==null||revisions.isEmpty())return;
        try{testJournal.markReported(revisions,System.currentTimeMillis());}catch(IOException kept){/* they stay unreported */}
    }
    public void cancelTest(){if(test!=null&&test.cancel()){event("Guided test cancelled");changed();}}
    /** Owner's answer to the effect prompt (true, false, or null for Skip); a guided test then writes the baseline back, a try keeps its value. */
    public void testEffect(Boolean observed){if(test==null||test.phase()!=GuidedTest.Phase.OBSERVE)return;test.ownerEffect(observed,now());stepTest();}
    /** Hides a finished test card; an outstanding one stays as an unfinished-test review. */
    public void closeTest(){if(test!=null&&test.terminal()){test=null;changed();}}
    /** Another profile was selected: a running test is interrupted and stays with its own profile. */
    public void profileSelected(){ScooterProfiles.Profile p=profiles.active();if(test!=null&&!test.terminal()&&(p==null||!p.id.equals(test.profileId))){test.onProfileSwitch(now());event("Guided test interrupted");changed();}}
    /**
     * A scooter switch (My scooters' Use, Find at a new address, an owner import, forgetting the current scooter): the
     * timeout tally starts again for a different profile (FindNearby.Timeouts.active), then profileSelected().
     */
    public void scooterSwitched(){ScooterProfiles.Profile p=profiles.active();timeouts.active(p==null?null:p.id);profileSelected();}
    /** What an unfinished test needs now; null when it no longer exists. Never writes. */
    public GuidedTest.Review reviewTest(String testId){
        TestJournal.Entry e=testJournal.find(testId);if(e==null)return null;ScooterProfiles.Profile p=profile();
        if(liveTest(testId))return new GuidedTest.Review(GuidedTest.ReviewState.WAITING,M.compatReviewTestRunning(),null,false);
        FeatureVariant v=(e.isTry()?CapabilityResolver.decideTry(e.feature,descriptor(),status(),runtime(e.feature)):CapabilityResolver.decideTest(e.feature,descriptor(),status(),runtime(e.feature))).variant;
        return GuidedTest.review(e,p==null?"":p.id,ready()&&!simulating(),descriptor(),status(),now(),v,testFirmwareConfirmed.contains(testId));
    }
    /** The owner accepts that the firmware changed since the test. */
    public void confirmTestFirmware(String testId){testFirmwareConfirmed.add(testId);changed();}
    /** One explicit tap: write the baseline back through the guided-restore admission. */
    public void restoreTest(String testId){
        if(testing()){notice(M.bleFinishTest());return;}
        TestJournal.Entry e=testJournal.find(testId);GuidedTest.Review r=reviewTest(testId);
        if(e==null||r==null||(r.state!=GuidedTest.ReviewState.RESTORE_NEEDED&&r.state!=GuidedTest.ReviewState.CHANGED_OUTSIDE)||!r.restorable){notice(r==null?M.bleTestNotFound():r.message);return;}
        CapabilityResolver.Decision d=e.isTry()?CapabilityResolver.admitTry(e.feature,e.baseline,descriptor(),status(),runtime(e.feature))
            :CapabilityResolver.admitTest(e.feature,e.baseline,descriptor(),status(),runtime(e.feature));
        if(!d.available()){logCommand(CommandLog.Kind.RESTORE,MutationGate.Origin.GUIDED_RESTORE,e.feature,e.baseline,CommandLog.Outcome.REFUSED,-1,d.reason,null,-1);notice(d.reasonMessage());return;}
        try{test=GuidedTest.restoreFrom(testJournal,e,d.variant,descriptor(),status(),now(),System.currentTimeMillis());test.inheritOutstandingReads(outstandingStatusReads);test.observe(this::testOutcome);}
        catch(IOException|IllegalArgumentException failed){notice(M.bleRestoreFailed());return;}
        event("Guided restore approved");stepTest();
    }
    /** Already back to the baseline by a fresh readback: restoration confirmed with no write. */
    public void markTestRestored(String testId){
        if(liveTest(testId)){notice(M.bleFinishTest());return;}
        TestJournal.Entry e=testJournal.find(testId);GuidedTest.Review r=reviewTest(testId);
        if(e==null||r==null||r.state!=GuidedTest.ReviewState.ALREADY_RESTORED){notice(r==null?M.bleTestNotFound():r.message);return;}
        try{GuidedTest.confirmAlreadyRestored(testJournal,e,System.currentTimeMillis());}catch(IOException|IllegalArgumentException failed){notice(M.bleTestRecordsUnavailable());return;}
        forgetTest(testId);
    }
    /** Keep the value it has now (changed outside the test) or dismiss: recorded as declined, never as restored. */
    public void keepTest(String testId){resolveDeclined(testId,"kept");}
    public void dismissTest(String testId){resolveDeclined(testId,"dismissed");}
    private void resolveDeclined(String testId,String note){
        if(liveTest(testId)){notice(M.bleFinishTest());return;}
        try{testJournal.resolve(testId,TestJournal.DECLINED,note,System.currentTimeMillis());}catch(IOException|IllegalArgumentException failed){notice(M.bleTestRecordsUnavailable());return;}
        forgetTest(testId);
    }
    private void forgetTest(String testId){testFirmwareConfirmed.remove(testId);if(test!=null&&test.terminal()&&testId.equals(test.testId()))test=null;changed();}
    /** A release already written to the scooter (OwnerRelease): a closed link leaves it unconfirmed, not cancelled. */
    private static boolean releaseSent(Mutation m){return m!=null&&m.sent&&OwnerRelease.KEY.equals(m.key);}
    private static boolean guided(Mutation m){return m.request!=null&&(m.request.origin==MutationGate.Origin.GUIDED_TEST||m.request.origin==MutationGate.Origin.GUIDED_RESTORE);}
    /**
     * Feeds the test's outputs back: a finished guided write releases the mutation, a wanted
     * 0x70 is queued, and a value from writeNow() (journalled already) goes through the gate.
     */
    private void stepTest(){
        if(test==null)return;
        test.tick(now());
        // A try's Try tap was the owner's consent: once its fresh baseline matches what the sheet showed, approve it under the try rule.
        if(test.keeps()&&test.phase()==GuidedTest.Phase.BASELINE){
            CapabilityResolver.Decision d=CapabilityResolver.admitTry(test.feature,test.target,descriptor(),status(),runtime(test.feature));
            if(!d.available()){test.cancel();notice(d.reasonMessage());}
            else if(!test.approve(now()))notice(test.noteMsg());
            else event("Try approved");
        }
        if(mutation!=null&&guided(mutation)&&!test.awaitingWrite()){String key=mutation.key;List<String> o=test.outcomeTexts();result(key,o.isEmpty()?RESULT_GUIDED_TEST:o.get(o.size()-1));clearMutation();message=M.bleStatusConnected();}
        if(test.wantsRead()&&gatt!=null&&authenticated)send(Protocol.frame(0x70,null));
        Integer value=test.writeNow();
        if(value!=null)guidedWrite(value);
        changed();
    }
    private void guidedWrite(int value){
        MutationGate.Request request=new MutationGate.Request(MutationGate.Kind.SET,test.feature,value,test.restoring()?MutationGate.Origin.GUIDED_RESTORE:MutationGate.Origin.GUIDED_TEST);
        CapabilityResolver.Decision d=check(request);
        if(!d.available()){test.onWriteRefused(now());refused(request,d);stepTest();return;}
        byte[] bytes;
        try{bytes=d.variant.decode==FeatureVariant.Decode.UT5_FEATURE?ScooterCommands.set(test.feature,value,statusFrame):d.variant.encode(value);}
        catch(IllegalArgumentException invalid){test.onWriteRefused(now());notice(refusal(invalid));stepTest();return;}
        if(!begin(request,d.variant,value,bytes,null)){test.onWriteRefused(now());stepTest();}
    }

    /**
     * Queues one admitted mutation. pump() rechecks its fresh admission and encoding immediately
     * before transmission; a request that became unsafe while queued is cancelled.
     */
    private boolean begin(MutationGate.Request request,FeatureVariant variant,int target,byte[] bytes,Long time){return begin(request,variant,target,bytes,time,null);}
    /** What the connection line says while a change is pending. */
    private Msg applying(String key){return key.equals("clock_sync")?M.bleStatusSettingClock():M.bleApplying(ScooterCommands.find(key).inSentence());}
    /** What the next begin() sends for the command log (a charge start's wire start, a clock sync's wall seconds) and its offset; taken once. */
    private Long nextLogTime;private Integer nextLogOffset;
    private boolean begin(MutationGate.Request request,FeatureVariant variant,int target,byte[] bytes,Long time,Consumer<Boolean> completion){return begin(request,variant,target,bytes,time,completion,null);}
    private boolean begin(MutationGate.Request request,FeatureVariant variant,int target,byte[] bytes,Long time,Consumer<Boolean> completion,Runnable sent){
        Long logTime=nextLogTime;Integer logOffset=nextLogOffset;nextLogTime=null;nextLogOffset=null;
        if(simulating())return completed(completion,false);
        CapabilityResolver.Decision again=check(request);
        if(!again.available()){if(request.feature.equals("pin"))Arrays.fill(bytes,(byte)0);refused(request,again);return completed(completion,false);}
        String key=request.feature;
        // No recorded faster reading comes from a read that crossed this write (FastRecording.write).
        fastRecording.write(now());
        mutation=new Mutation(key,bytes[3]&255,target,++mutationSequence);Mutation pending=mutation;mutation.time=time;mutation.logTime=logTime;mutation.logOffset=logOffset;mutation.bytes=bytes;mutation.request=request;mutation.variant=variant;mutation.completion=completion;mutation.sentHook=sent;
        message=applying(key);changed();send(bytes);
        return mutation==pending;
    }
    private void mutationTimeout(int session,long token){if(simulating())return;if(session!=generation||mutation==null||mutation.token!=token)return;if(guided(mutation)&&test!=null)test.onMutationTimeout(mutation.ack,now());String key=mutation.key;boolean missing=key.equals("clock_sync")||statusFrame==null||ScooterCommands.find(key).payloadOffset>=statusFrame.data.length-1;String text=mutation.ack&&missing?RESULT_ACCEPTED_UNREADABLE:RESULT_NOT_CONFIRMED;result(key,text);
        // A guided write's timeout is its test's journalled outcome (testOutcome).
        if(!guided(mutation)){CommandLog.Outcome outcome=CommandLog.expired(mutation.ack,!missing,mutation.lastRead,mutation.target);
            logMutation(mutation,outcome,-1,outcome==CommandLog.Outcome.READBACK_OTHER?mutation.lastRead:null);}
        clearMutation();failed(M.bleFailedNotConfirmed(),true,ConnectionEventLog.Reason.COMMAND_CONFIRMATION_TIMEOUT,-1);}
    /**
     * A settings read to bind on: the lock byte at payload offset 2 is present and plausible. The UT5 MAX
     * keeps its full 14-byte minimum; other models may send less (the N65i sends ten bytes), and every
     * field reader checks its own bounds, so missing fields read as unknown.
     */
    private boolean statusRead(Protocol.Frame f){return f.cmd==0x70&&f.error()==0&&f.data.length>=4&&(f.data[3]&255)<=1&&(f.data.length>=14||!ModelRegistry.ut5Max(transportDescriptor()));}
    /**
     * The model this connection has shown so far. On first pairing the profile has no serial until
     * remember() binds it, so the transport's verified serial (or this scan's Model ID) decides.
     */
    /** This session's connection attempts for one scooter, which the connection-details offer counts and shares. */
    private final ConnectionReport.Journal journal=new ConnectionReport.Journal();
    public List<ConnectionEventLog.Record> connectionAttempts(String profileId){return journal.records(profileId);}
    public List<String> connectionActivity(String profileId){return journal.activity(profileId);}
    /** The Model ID this scooter advertised, kept after a failed first connection, or its saved one; "" when unknown. */
    public String advertisedModelId(ScooterProfiles.Profile p){
        if(p==null)return "";
        return pendingAdvertised!=null&&profile!=null&&profile.id.equals(p.id)?pendingAdvertised.pid:p.advertisedPid;
    }
    /** The transport its advertisement suggested ("standard", an e-bike or wearable), or "unknown" without one. */
    public String advertisedTransport(ScooterProfiles.Profile p){
        return p!=null&&pendingAdvertised!=null&&profile!=null&&profile.id.equals(p.id)?pendingAdvertised.hint.name().toLowerCase(Locale.ROOT):"unknown";
    }
    /** Whether startDiscovery() would start now: connected, no check or guided test running, not recording (a ride,
     *  charge capture or charge measurement) and no change pending. */
    public boolean discoveryAllowed(){
        if(discovering||testing()||recording)return false;
        if(simulating())return simulation!=null&&ready();
        return ready()&&mutation==null&&!pinReadPending;
    }
    private DeviceDescriptor transportDescriptor(){
        ScooterProfiles.Profile p=profile();
        String s=!serial.isEmpty()?serial:p==null?"":p.serial;
        String saved=p==null?"":p.advertisedPid;
        String pid=pendingAdvertised!=null&&gatt!=null&&gatt.getDevice().getAddress().equals(pendingAdvertisedMac)?FindNearby.liveModelId(pendingAdvertised.pid,pendingAdvertised.marker,s,saved):saved;
        return DeviceDescriptor.of(s,pid,1,null,false,DeviceDescriptor.Transport.STANDARD,p==null?0:p.role);
    }
    private void startRecheck(ProximityFollowUp.Recheck r){
        recheck=r;long token=++recheckSequence;event("Proximity change sent before the link dropped; confirming after reconnect");
        handler.postDelayed(()->{if(recheck==r&&token==recheckSequence)endRecheck(ProximityFollowUp.Verdict.EXPIRED,null);},ProximityFollowUp.RECHECK_WINDOW_MS+250);
    }
    /** The reconnect's first status read (offset 13 bit 0 on the UT5 MAX) confirms the dropped proximity change, or not. */
    private void confirmRecheck(){
        if(recheck==null||simulating())return;Integer read=featureValue(ProximityFollowUp.KEY);
        endRecheck(recheck.judge(profile==null?null:profile.id,serial,read,now()),read);
    }
    /** Ends the recheck once: its result on this scooter's row, a readback event in the command log, a notice and the completion. */
    private void endRecheck(ProximityFollowUp.Verdict v,Integer read){
        ProximityFollowUp.Recheck r=recheck;if(r==null)return;recheck=null;++recheckSequence;
        String text=r.result(v,read);if(text!=null&&r.profileId.equals(resultsProfileId))result(ProximityFollowUp.KEY,text);
        CommandLog.Outcome outcome=r.outcome(v);
        if(outcome!=null)logCommand(commandKind(r.request),r.request.origin,ProximityFollowUp.KEY,r.target,outcome,-1,null,read,Math.min(24L*3600*1000,Math.max(0,now()-r.sentMs)));
        event("Proximity change after reconnect: "+v.name().toLowerCase(Locale.ROOT).replace('_',' '));
        String shown=r.notice(v);if(shown!=null)notice(shown);else changed();
        Consumer<Boolean> completion=r.completion;r.completion=null;completed(completion,r.success(v));
    }
    private void confirmMutation(Protocol.Frame f){if(simulating())return;if(mutation==null||!mutation.ack||mutation.key.equals("clock_sync")||guided(mutation))return;ScooterCommands.Feature feature=ScooterCommands.find(mutation.key);if(mutation.time!=null){Long actual=ScooterCommands.timeReadback(f);if(actual!=null&&actual.equals(mutation.time)){logMutation(mutation,CommandLog.Outcome.READBACK_SAME,-1,null);finishMutation(M.bleChargeStartConfirmed());}}else{Integer value=mutation.variant!=null&&mutation.variant.decode!=FeatureVariant.Decode.UT5_FEATURE?mutation.variant.read(StatusFields.of(f,now())):feature.readback(f);if(value!=null)mutation.lastRead=value;if(value!=null&&value==mutation.target){logMutation(mutation,CommandLog.Outcome.READBACK_SAME,-1,value);if(feature.key.equals("headlight")||feature.key.equals("auto_sensor"))finishMutation(M.bleSettingConfirmed(feature.label()),RESULT_SETTING_CONFIRMED);else finishMutation(M.bleLabelConfirmed(feature.label()));}}}
    private void finishMutation(Msg text){String key=mutation.key;Consumer<Boolean> completion=mutation.completion;mutation.completion=null;result(key,RESULT_CONFIRMED);clearMutation();notice(text);completed(completion,true);}
    private void finishMutation(Msg text,String evidence){String key=mutation.key;Consumer<Boolean> completion=mutation.completion;mutation.completion=null;result(key,evidence);clearMutation();notice(text);completed(completion,true);}
    private void clearMutation(){Consumer<Boolean> completion=mutation==null?null:mutation.completion;if(mutation!=null){for(Iterator<byte[]> i=queue.iterator();i.hasNext();)if(i.next()==mutation.bytes)i.remove();if(mutation.desiredPin!=null){Arrays.fill(mutation.desiredPin,'\u0000');Arrays.fill(mutation.bytes,(byte)0);}}mutation=null;completed(completion,false);}
    // Results describe this session only. Neither row captions nor Command evidence reload old outcomes.
    private void result(String key,String text){commandResults.put(key,text);resultTimes.put(key,System.currentTimeMillis());}
    /** A reconnect keeps this session's results (a cancelled change stays visible); another scooter starts clean. */
    private void loadResults(){String id=profile==null?null:profile.id;if(id!=null&&id.equals(resultsProfileId))return;commandResults.clear();resultTimes.clear();experimentBaselines.clear();resultsProfileId=id;}
    /** The English result tokens (commandResults(), ResultEvidence): ids, never shown as they are. */
    private static final String RESULT_CONFIRMED="Confirmed",RESULT_SETTING_CONFIRMED="Setting confirmed by readback; light output not measured",
            RESULT_CLOCK_ACCEPTED="Accepted; no clock readback available",RESULT_ACCEPTED_UNREADABLE="Accepted; state not exposed by firmware",
            RESULT_NOT_CONFIRMED="Change not confirmed",RESULT_REJECTED="Rejected (",RESULT_CANCELLED="Cancelled before sending",RESULT_GUIDED_TEST="Guided test";
}
