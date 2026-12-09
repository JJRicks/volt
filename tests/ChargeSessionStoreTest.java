package com.jjricks.volt;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;

public final class ChargeSessionStoreTest {
    static int checks;
    static final long WALL=1_800_000_000_000L, MONO=1_000_000L;
    static void check(boolean value,String message){checks++;if(!value)throw new AssertionError(message);}
    static void near(double expected,Double actual,String message){check(actual!=null&&Math.abs(actual-expected)<.0001,message+": "+actual);}
    static ChargeSessionStore.Value value(Double v,long mono){return new ChargeSessionStore.Value(v,mono,0x72);}
    static ChargeSessionStore.Frame frame(long mono,double soc){return new ChargeSessionStore.Frame(WALL+mono-MONO,mono,value(1d,mono),value(soc,mono),value(52d,mono),value(-2d,mono),value(23d,mono));}
    static ChargeSessionStore.Frame electrical(long offset,double soc,double volts,double amps){
        long mono=MONO+offset;return new ChargeSessionStore.Frame(WALL+offset,mono,value(1d,mono),value(soc,mono),value(volts,mono),value(amps,mono),value(23d,mono));
    }
    static ChargeSessionStore startup()throws Exception{
        ChargeSessionStore store=store();store.start("one",ChargeSessionStore.Charger.HIGH_SPEED,WALL,MONO);
        check(store.sample(electrical(0,73,51.398,-1.98)),"Real low-power startup sample accepted");return store;
    }
    static boolean watts(ChargeSessionStore store,long offset,double watts)throws Exception{return store.sample(electrical(offset,73,53,-watts/53));}
    static List<ChargeSessionStore.HistoryPoint> finish(ChargeSessionStore store)throws Exception{
        store.stop(ChargeSessionStore.Stop.STOPPED);return store.recordings("one").get(0).points;
    }
    static void sustainedElectricalChanges()throws Exception{
        ChargeSessionStore trace=startup();
        check(!watts(trace,10000,400)&&!watts(trace,20000,400),"Large new power awaits independent confirmation");
        check(trace.sampleCount()==1&&trace.lastFreshMono()==MONO+20000,"Fresh candidates keep capture alive without being saved");
        check(watts(trace,30000,400),"Sustained 400 W startup no longer waits for the old 305.30412 W threshold");
        check(watts(trace,40000,410),"Confirmed new power records normally at the next interval");
        check(trace.sample(electrical(881866,84,53.949,-5.65)),"Actual later 304.81185 W sample remains accepted");
        List<ChargeSessionStore.HistoryPoint> points=finish(trace);
        check(points.size()==4&&points.get(1).mono==MONO+30000,"Rejected candidates are not backfilled");
        near(-101.76804,points.get(0).power,"Exact initial signed power preserved");
        near(-400,points.get(1).power,"Confirming real measurement preserved");
        near(-304.81185,points.get(3).power,"Actual resumed sample preserved");
        check(points.get(1).gap&&!points.get(2).gap&&points.get(3).gap,"Confirmation and actual missing time break continuity; subsequent samples reconnect");

        ChargeSessionStore transientSpike=startup();
        check(!watts(transientSpike,10000,400)&&watts(transientSpike,20000,104),"Isolated spike remains excluded and normal power resumes");
        check(!watts(transientSpike,30000,400)&&!watts(transientSpike,40000,400)&&watts(transientSpike,50000,400),"A normal committed sample resets pending confirmation");
        points=finish(transientSpike);
        check(points.size()==3&&points.get(1).gap&&points.get(2).gap,"No isolated spike is persisted or connected across");

        ChargeSessionStore rapid=startup();
        for(int t=10000;t<30000;t+=1000)check(!watts(rapid,t,400),"Rapid fresh packets cannot shorten the confirmation window");
        check(watts(rapid,30000,400)&&rapid.sampleCount()==2,"Three cadence-spaced observations confirm after twenty seconds");
        finish(rapid);

        ChargeSessionStore changing=startup();
        check(!watts(changing,10000,400)&&!watts(changing,20000,800)&&!watts(changing,30000,400)
                &&!watts(changing,40000,400)&&watts(changing,50000,400),"Incompatible outliers restart rather than accumulate confirmation");
        finish(changing);

        ChargeSessionStore expired=startup();
        check(!watts(expired,10000,400)&&!watts(expired,20000,400)&&!watts(expired,50001,400)
                &&!watts(expired,60001,400)&&watts(expired,70001,400),"Confirmation cannot bridge a gap longer than twenty-five seconds");
        check(finish(expired).get(1).gap,"Accepted post-gap power starts a distinct segment");

        ChargeSessionStore invalid=startup();
        check(!watts(invalid,10000,400)&&!watts(invalid,20000,400),"Invalid-input fixture has two candidates");
        ChargeSessionStore.Frame stale=electrical(30000,73,53,-400d/53);
        check(!invalid.sample(new ChargeSessionStore.Frame(stale.wall,stale.mono,value(1d,MONO),stale.soc,stale.voltage,stale.current,stale.temperature)),"Stale charge state cannot confirm new power");
        check(!watts(invalid,40000,400)&&!watts(invalid,50000,400)&&watts(invalid,60000,400),"Unusable frame resets pending confirmation");
        finish(invalid);

        ChargeSessionStore voltage=startup();
        check(!voltage.sample(electrical(10000,73,56,-2))&&!voltage.sample(electrical(20000,73,56,-2))
                &&voltage.sample(electrical(30000,73,56,-2)),"Sustained valid voltage change also establishes a fresh baseline");
        check(finish(voltage).get(1).gap,"Voltage baseline change never joins the rejected interval");

        ChargeSessionStore falling=store();falling.start("one",ChargeSessionStore.Charger.HIGH_SPEED,WALL,MONO);
        check(watts(falling,0,400)&&!watts(falling,10000,104)&&!watts(falling,20000,104)&&watts(falling,30000,104),"Sustained large power decrease also recovers");
        finish(falling);

        ChargeSessionStore recovered=startup();check(!watts(recovered,10000,400),"Recovery fixture starts a pending candidate");
        recovered.markGap();
        check(watts(recovered,20000,400)&&watts(recovered,30000,410),"Verified recovery immediately establishes its own electrical baseline");
        points=finish(recovered);check(points.get(1).gap&&!points.get(2).gap,"Recovery keeps its explicit gap");

        ChargeSessionStore restarted=startup();
        check(!watts(restarted,10000,400)&&!watts(restarted,20000,400),"Session-reset fixture stops with pending evidence");
        finish(restarted);restarted.start("one",ChargeSessionStore.Charger.HIGH_SPEED,WALL+30000,MONO+30000);
        check(restarted.sample(electrical(30000,73,51.398,-1.98))&&!watts(restarted,40000,400)&&!watts(restarted,50000,400)
                &&watts(restarted,60000,400),"A new session cannot inherit prior confirmation");
        finish(restarted);

        ChargeSessionStore bounded=startup();
        for(int t=10000;t<=40000;t+=10000){
            check(!bounded.sample(electrical(t,73,101,-2)),"Sustained invalid voltage never becomes accepted");
            check(!bounded.sample(electrical(t,73,53,-31)),"Sustained invalid current never becomes accepted");
        }
        check(bounded.sampleCount()==1,"Confirmation does not bypass physical limits");finish(bounded);
    }
    static ChargingEstimate.Result estimate(double soc,Double amps){
        return ChargingEstimate.calculate(new ChargingEstimate.Value(1d,true,100),new ChargingEstimate.Value(52d,true,100),
                new ChargingEstimate.Value(amps,true,100),new ChargingEstimate.Value(soc,true,100),
                new ChargingEstimate.Value(14.5,true,100),new ChargingEstimate.Value(100d,true,100));
    }
    static ChargingEstimate.Result observed(ChargeSessionStore.Curve curve,double soc,Double amps){
        return ChargingEstimate.withObservedCurve(estimate(soc,amps),new ChargingEstimate.Value(soc,true,100),curve);
    }
    static ChargeSessionStore store()throws Exception{return new ChargeSessionStore(Files.createTempDirectory("charge-test-").toFile());}
    static void session(ChargeSessionStore store,String profile,ChargeSessionStore.Charger charger,int start,int end,long perPercent,boolean gap,boolean rollback)throws Exception{
        session(store,profile,charger,start,end,perPercent,gap,rollback,soc->2);
    }
    static void session(ChargeSessionStore store,String profile,ChargeSessionStore.Charger charger,int start,int end,long perPercent,boolean gap,boolean rollback,java.util.function.DoubleUnaryOperator amps)throws Exception{
        store.start(profile,charger,WALL,MONO);
        long finish=MONO+(end-start)*perPercent;
        for(long t=MONO;t<=finish;t+=10000){double soc=start+(t-MONO)/perPercent;
            if(gap&&t==MONO+5*perPercent)store.markGap();
            if(rollback&&t>=MONO+7*perPercent&&t<MONO+8*perPercent)soc-=3;
            ChargeSessionStore.Frame f=frame(t,soc);
            store.sample(new ChargeSessionStore.Frame(f.wall,f.mono,f.state,f.soc,f.voltage,value(-amps.applyAsDouble(soc),t),f.temperature));
        }
        store.stop(ChargeSessionStore.Stop.STOPPED);
    }
    /** One stock charge from start to end that takes perPercent below slowFrom and slowPerPercent from there. */
    static void taperedSession(ChargeSessionStore store,int start,int slowFrom,int end,long perPercent,long slowPerPercent)throws Exception{
        store.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        long knee=MONO+(slowFrom-start)*perPercent,finish=knee+(end-slowFrom)*slowPerPercent;
        for(long t=MONO;t<=finish;t+=10000){
            double soc=t<=knee?start+(t-MONO)/perPercent:slowFrom+(t-knee)/slowPerPercent;
            store.sample(frame(t,soc));
        }
        store.stop(ChargeSessionStore.Stop.STOPPED);
    }
    static ChargeSessionStore.Curve curve(ChargeSessionStore store,String profile,ChargeSessionStore.Charger charger)throws Exception{return store.snapshot().curves.get(ChargeSessionStore.key(profile,charger));}
    /** Backup staging reads and re-associates journals without opening a store or recovering them. */
    static void journals()throws Exception{
        File folder=Files.createTempDirectory("charge-journal-test-").toFile();ChargeSessionStore store=new ChargeSessionStore(folder);
        session(store,"source-1",ChargeSessionStore.Charger.HIGH_SPEED,40,60,60000,false,false);
        File saved=folder.listFiles((d,n)->n.endsWith(".csv"))[0];byte[] before=Files.readAllBytes(saved.toPath());
        ChargeSessionStore.Journal journal=ChargeSessionStore.inspectJournal(saved);
        check(journal.profile.equals("source-1")&&journal.startedWall==WALL&&journal.startedMono==MONO&&journal.finished,"journal header facts are read");
        ChargeSessionStore.reassignJournal(saved,"local-2");byte[] after=Files.readAllBytes(saved.toPath());
        String a=new String(before,StandardCharsets.UTF_8),b=new String(after,StandardCharsets.UTF_8);
        check(ChargeSessionStore.inspectJournal(saved).profile.equals("local-2")&&a.substring(a.indexOf('\n')).equals(b.substring(b.indexOf('\n')))&&b.startsWith("charge-v2,local-2,HIGH_SPEED,"),"reassignment changes only the header profile");
        check(!new File(saved.getPath()+".mapping").exists(),"no temporary mapping file remains");
        File active=new File(folder,UUID.randomUUID()+".active");Files.write(active.toPath(),("charge-v2,source-1,STOCK,"+WALL+","+MONO+"\n").getBytes(StandardCharsets.UTF_8));
        check(!ChargeSessionStore.inspectJournal(active).finished&&active.exists(),"an unfinished journal is inspected without being finalized");
        for(String bad:new String[]{"charge-v3,a,STOCK,1,1\n","charge-v2,../x,STOCK,1,1\n","charge-v2,a,NONE,1,1\n","charge-v2,a,STOCK,1,1\nend,STOPPED\nend,STOPPED\n","charge-v2,a,STOCK,0,1\n"}){
            File file=new File(folder,UUID.randomUUID()+".csv");Files.write(file.toPath(),bad.getBytes(StandardCharsets.UTF_8));
            boolean refused=false;try{ChargeSessionStore.inspectJournal(file);}catch(IOException expected){refused=true;}check(refused,"unreadable journal refused: "+bad.trim());
            refused=false;try{ChargeSessionStore.reassignJournal(file,"x");}catch(IOException expected){refused=true;}check(refused&&Arrays.equals(Files.readAllBytes(file.toPath()),bad.getBytes(StandardCharsets.UTF_8)),"unreadable journal is never rewritten");
        }
        boolean refused=false;try{ChargeSessionStore.reassignJournal(saved,"bad/profile");}catch(IOException expected){refused=true;}check(refused,"invalid destination refused");
    }
    /** Volt's own charging schedule holds current off; the journal waits, marks it and stays one session. */
    static void schedulePause()throws Exception{
        File folder=Files.createTempDirectory("charge-pause-test-").toFile();ChargeSessionStore store=new ChargeSessionStore(folder);
        store.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        long t=MONO;for(;t<MONO+30*60000L;t+=10000)check(store.sample(frame(t,40+(t-MONO)/60000)),"Charging before the pause samples");
        long pauseAt=t,hours=3*3600000L;
        store.pause(WALL+pauseAt-MONO,pauseAt);
        check(store.paused()&&store.active(),"A scheduled pause keeps the journal open");
        check(!store.sample(new ChargeSessionStore.Frame(WALL+pauseAt-MONO+10000,pauseAt+10000,value(0d,pauseAt+10000),value(70d,pauseAt+10000),value(52d,pauseAt+10000),value(0d,pauseAt+10000),null)),"Paused off readings are never sampled");
        for(long h=pauseAt;h<pauseAt+hours;h+=10000)store.heartbeat(h);
        check(store.lastFreshMono()==pauseAt+hours-10000&&store.sampleCount()==180,"Fresh off readings keep a paused capture alive without samples");
        store.pause(WALL+pauseAt-MONO+hours,pauseAt+hours);
        check(store.paused(),"A repeated pause call adds no second marker");
        long resumeAt=pauseAt+hours;store.resume(WALL+resumeAt-MONO,resumeAt);
        check(!store.paused(),"Resume reopens sampling");
        for(t=resumeAt;t<resumeAt+30*60000L;t+=10000)check(store.sample(frame(t,70+(t-resumeAt)/60000)),"Charging after the pause samples");
        store.stop(ChargeSessionStore.Stop.STOPPED);
        ChargeSessionStore.HistorySession saved=store.recordings("one").get(0);
        check(store.recordings("one").size()==1&&saved.pauses==1&&saved.pausedMs==hours,"One recording keeps the exact pause interval");
        check(saved.points.size()==360&&saved.points.get(180).gap&&!saved.points.get(181).gap&&!saved.points.get(179).gap,"Only the first resumed sample starts a new segment");
        ChargeSessionStore.Curve curve=store.snapshot().curves.get(ChargeSessionStore.key("one",ChargeSessionStore.Charger.STOCK));
        check(curve!=null&&curve.qualifiedSessions==1,"Coverage is judged on charging time, so a paused charge still qualifies");
        StringWriter json=new StringWriter();store.exportJson("one",json);
        check(json.toString().contains("\"schedule_pauses\":[{\"start_wall_ms\":"+(WALL+pauseAt-MONO)+",\"start_elapsed_ms\":"+pauseAt
                +",\"end_wall_ms\":"+(WALL+resumeAt-MONO)+",\"end_elapsed_ms\":"+resumeAt+"}]"),"Export names the paused interval");
        File journal=folder.listFiles((d,n)->n.endsWith(".csv"))[0];
        check(ChargeSessionStore.inspectJournal(journal).finished,"A paused journal remains a valid backup journal");

        // The schedule's OFF confirmation can arrive before charging resumes: the open pause holds briefly.
        ChargeSessionStore grace=store();grace.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        check(grace.holdsSchedulePause(true,MONO+1000),"An armed plan holds the pause");
        check(!grace.holdsSchedulePause(false,MONO+2000),"Without an open pause there is nothing to hold");
        grace.holdsSchedulePause(true,MONO+3000);grace.pause(WALL+3000,MONO+3000);
        check(grace.holdsSchedulePause(false,MONO+4000),"A plan cancelled before charging resumes keeps the recorded pause");
        check(grace.holdsSchedulePause(false,MONO+3000+ChargeSessionStore.PAUSE_RELEASE_GRACE_MS-1),"The pause holds until its grace ends");
        check(!grace.holdsSchedulePause(false,MONO+3000+ChargeSessionStore.PAUSE_RELEASE_GRACE_MS),"After the grace an off charger ends the recording as before");
        grace.stop(ChargeSessionStore.Stop.STOPPED);grace.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO+10_000_000L);
        check(!grace.holdsSchedulePause(false,MONO+10_000_001L),"A new recording starts with no inherited grace");

        ChargeSessionStore limited=store();limited.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        for(int i=0;i<ChargeSessionStore.MAX_PAUSES;i++){limited.pause(WALL+i*2,MONO+i*2);limited.resume(WALL+i*2+1,MONO+i*2+1);}
        check(limited.active(),ChargeSessionStore.MAX_PAUSES+" pauses fit one recording");
        limited.pause(WALL+100,MONO+100);
        check(!limited.active()&&limited.recordings("one").get(0).stop==ChargeSessionStore.Stop.LIMIT,"One more pause ends the recording at its limit");

        ChargeSessionStore open=store();open.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        open.sample(frame(MONO,50));open.pause(WALL+10000,MONO+10000);
        long lastHeard=MONO+10000+3*3600000L;for(long h=MONO+10000;h<=lastHeard;h+=10000)open.heartbeat(h);
        open.stop(ChargeSessionStore.Stop.STOPPED);
        ChargeSessionStore.HistorySession ended=open.recordings("one").get(0);
        check(ended.pauses==1&&ended.pausedMs==3*3600000L,"A recording that ends inside its pause keeps the pause length, not 0 min: "+ended.pausedMs);
        StringWriter openJson=new StringWriter();open.exportJson("one",openJson);
        check(openJson.toString().contains("\"end_wall_ms\":"+(WALL+lastHeard-MONO)+",\"end_elapsed_ms\":"+lastHeard)&&!open.paused(),
                "Stopping while paused closes the pause at its last fresh reading");

        for(String bad:new String[]{"charge-v2,a,STOCK,1,1\np,1,1,0\n","charge-v2,a,STOCK,1,1\np,1,2,1\np,1,3,1\n","charge-v1,a,STOCK,1,1\np,1,1,1\n",
                "charge-v2,a,STOCK,1,1\nend,STOPPED\np,1,1,1\n","charge-v2,a,STOCK,1,1\np,1,9,1\np,1,8,0\n","charge-v2,a,STOCK,1,1\np,0,1,1\n","charge-v2,a,STOCK,1,1\np,1,1,3\n","charge-v2,a,STOCK,1,1\np,1,2,2\np,1,3,1\n"}){
            File file=new File(folder,UUID.randomUUID()+".csv");Files.write(file.toPath(),bad.getBytes(StandardCharsets.UTF_8));
            boolean refused=false;try{ChargeSessionStore.inspectJournal(file);}catch(IOException expected){refused=true;}
            check(refused,"malformed pause markers refused: "+bad.replace('\n','|'));file.delete();
        }
    }
    /**
     * A charger that cuts out below 99% (an owner's overheating stock charger stopped at 85%) pauses the
     * recording instead of ending it; charging that returns resumes it, and a charger that stays off ends it
     * after CHARGER_PAUSE_MAX_MS. The pause is excluded from coverage and exported apart from schedule pauses.
     */
    static void chargerPause()throws Exception{
        File folder=Files.createTempDirectory("charge-charger-pause-test-").toFile();ChargeSessionStore store=new ChargeSessionStore(folder);
        store.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        long t=MONO;for(;t<MONO+30*60000L;t+=10000)check(store.sample(frame(t,60+(t-MONO)/60000)),"Charging before the cutout samples");
        long offAt=t,off=12*60000L;
        check(store.chargerStopped(WALL+offAt-MONO,offAt)==ChargeSessionStore.ChargerOff.PAUSED,"The first off reading opens a charger pause");
        check(store.active()&&store.paused()&&store.chargerPaused(),"A charger pause keeps the recording open");
        for(long h=offAt+10000;h<offAt+off;h+=10000)check(store.chargerStopped(WALL+h-MONO,h)==ChargeSessionStore.ChargerOff.WAITING,"Off readings wait for the charger");
        check(store.lastFreshMono()==offAt+off-10000&&store.sampleCount()==180,"Waiting keeps the capture alive without samples");
        long resumeAt=offAt+off;store.resume(WALL+resumeAt-MONO,resumeAt);
        check(!store.paused()&&!store.chargerPaused(),"Charging again resumes the recording");
        for(t=resumeAt;t<resumeAt+30*60000L;t+=10000)check(store.sample(frame(t,90+(t-resumeAt)/600000)),"Charging after the cutout samples");
        long secondAt=t;
        check(store.chargerStopped(WALL+secondAt-MONO,secondAt)==ChargeSessionStore.ChargerOff.PAUSED,"A second cutout opens a second pause");
        long h=secondAt;for(;h-secondAt<ChargeSessionStore.CHARGER_PAUSE_MAX_MS;h+=10000)
            check(store.chargerStopped(WALL+h-MONO,h)==ChargeSessionStore.ChargerOff.WAITING||h==secondAt,"It waits up to the limit");
        check(store.chargerStopped(WALL+h-MONO,h)==ChargeSessionStore.ChargerOff.ENDED,"A charger still off after the limit ends the recording");
        store.stop(ChargeSessionStore.Stop.CHARGING_ENDED);
        ChargeSessionStore.HistorySession saved=store.recordings("one").get(0);
        check(saved.stop==ChargeSessionStore.Stop.CHARGING_ENDED&&saved.chargerPauses==2&&saved.pauses==0,"Both cutouts are charger pauses, none a schedule pause");
        check(saved.chargerPausedMs==off+(h-10000-secondAt)&&saved.pausedMs==0,"Each charger pause keeps its length: "+saved.chargerPausedMs);
        check(saved.points.get(180).gap&&!saved.points.get(181).gap,"The first sample after the cutout starts a new segment");
        ChargeSessionStore.Curve curve=store.snapshot().curves.get(ChargeSessionStore.key("one",ChargeSessionStore.Charger.STOCK));
        check(curve!=null&&curve.qualifiedSessions==1,"Waiting for the charger is not missing data: the charge still qualifies");
        StringWriter json=new StringWriter();store.exportJson("one",json);
        check(json.toString().contains("\"schedule_pauses\":[],\"charger_pauses\":[{\"start_wall_ms\":"+(WALL+offAt-MONO)+",\"start_elapsed_ms\":"+offAt
                +",\"end_wall_ms\":"+(WALL+resumeAt-MONO)+",\"end_elapsed_ms\":"+resumeAt+"},{"),"Export lists charger pauses apart from schedule pauses");
        File journal=folder.listFiles((d,n)->n.endsWith(".csv"))[0];
        check(ChargeSessionStore.inspectJournal(journal).finished,"A journal with charger pauses is a valid backup journal");

        // A schedule pause whose grace has run out still ends the recording on an off reading, as before.
        ChargeSessionStore scheduled=store();scheduled.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        scheduled.sample(frame(MONO,50));scheduled.pause(WALL+10000,MONO+10000);
        check(scheduled.chargerStopped(WALL+20000,MONO+20000)==ChargeSessionStore.ChargerOff.ENDED&&!scheduled.chargerPaused(),"An expired schedule pause is not turned into a charger pause");
        check(store().chargerStopped(WALL,MONO)==ChargeSessionStore.ChargerOff.ENDED,"No recording, nothing to pause");
    }
    /** Completed charges below 80% give the charge accepted per gauge point, catch-up included. */
    static void gaugeChargeCheck()throws Exception{
        ChargeSessionStore s=store();
        charge(s,"one",40,ChargeSessionStore.Stop.COMPLETE);
        BatteryCapacityEstimate.ChargeEvidence e=s.snapshot().gaugeCharge.get("one");
        check(e!=null&&e.sessions==1&&Math.abs(e.points-59)<1e-9,"Counted from the first percentage change (41%) to 100%");
        check(Math.abs(e.ah-2*59*60/3600.0)<1e-6,"2 A for 59 one-minute percentage steps: "+(e==null?null:e.ah));
        charge(s,"one",40,ChargeSessionStore.Stop.STOPPED);
        charge(s,"one",85,ChargeSessionStore.Stop.COMPLETE);
        charge(s,"two",40,ChargeSessionStore.Stop.COMPLETE);
        BatteryCapacityEstimate.ChargeEvidence again=s.snapshot().gaugeCharge.get("one");
        check(again.sessions==1&&Math.abs(again.ah-e.ah)<1e-9,"Stopped charges and starts above 80% are not counted");
        check(s.snapshot().gaugeCharge.get("two").sessions==1,"Each scooter keeps its own charging check");
        // A four-minute Bluetooth loss at 76%: charging may have stopped and restarted unseen.
        ChargeSessionStore gap=store();chargeWithGap(gap,"one",40,76);
        BatteryCapacityEstimate.ChargeEvidence resumed=gap.snapshot().gaugeCharge.get("one");
        check(resumed!=null&&Math.abs(resumed.points-23)<1e-9,"Counting restarts at the first percentage change after the gap (77%)");
        check(Math.abs(resumed.ah-2*23*60/3600.0)<1e-6,"The unobserved four minutes add no charge: "+(resumed==null?null:resumed.ah));
        ChargeSessionStore late=store();chargeWithGap(late,"one",40,85);
        check(late.snapshot().gaugeCharge.get("one")==null,"A restart above 80% is not counted");
        // A rejected frame between normal 10 s samples is flagged too, but nothing went unobserved.
        ChargeSessionStore flagged=store();flagged.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        for(long t=MONO;t<=MONO+60*60000L;t+=10000){if(t==MONO+30*60000L)flagged.markGap();flagged.sample(frame(t,Math.floor(40+(t-MONO)/60000.0)));}
        flagged.stop(ChargeSessionStore.Stop.COMPLETE);
        BatteryCapacityEstimate.ChargeEvidence kept=flagged.snapshot().gaugeCharge.get("one");
        check(kept!=null&&Math.abs(kept.points-59)<1e-9&&Math.abs(kept.ah-2*59*60/3600.0)<1e-6,"A flagged normal-length step keeps the charge");
    }
    private static void chargeWithGap(ChargeSessionStore s,String profile,int start,int gapAt)throws Exception{
        s.start(profile,ChargeSessionStore.Charger.STOCK,WALL,MONO);long t=MONO;double soc=start;
        for(;soc<gapAt;t+=10000){soc=Math.floor(start+(t-MONO)/60000.0);s.sample(frame(t,soc));}
        s.markGap();long resume=t+240000;
        for(t=resume;soc<100;t+=10000){soc=Math.floor(gapAt+(t-resume)/60000.0);s.sample(frame(t,soc));}
        s.stop(ChargeSessionStore.Stop.COMPLETE);
    }
    private static void charge(ChargeSessionStore s,String profile,int start,ChargeSessionStore.Stop stop)throws Exception{
        s.start(profile,ChargeSessionStore.Charger.STOCK,WALL,MONO);
        for(long t=MONO;t<=MONO+(100-start)*60000L;t+=10000){
            double soc=Math.floor(start+(t-MONO)/60000.0);
            s.sample(frame(t,soc));
        }
        s.stop(stop);
    }
    /**
     * The charging tile's pair beside a scooter's own limit (council review of #422 at baccf967, finding 1): two past
     * charges that stop at a 95% limit, five minutes a percent, make the time to the limit longer than the current-rate
     * time to 100%. The tile shows the time to the limit unchanged and a time to 100% no shorter than it: the owner's
     * choice (Nov 12 2026) adds the percent above the limit at the rate those charges took to it (over its last 5%),
     * 225 minutes from 50% to 95% giving 250 to 100%, and its spoken status names that source, not the current rate.
     */
    static void tilePairOrder()throws Exception{
        ChargeSessionStore s=store();
        for(int n=0;n<2;n++)session(s,"one",ChargeSessionStore.Charger.STOCK,40,95,300000,false,false);
        ChargeSessionStore.Curve c=curve(s,"one",ChargeSessionStore.Charger.STOCK);
        ChargingEstimate.Value on=new ChargingEstimate.Value(1d,true,100),soc=new ChargingEstimate.Value(50d,true,100),ah=new ChargingEstimate.Value(14.5,true,100);
        ChargingEstimate.Result baseline=ChargingEstimate.calculate(on,new ChargingEstimate.Value(52d,true,100),new ChargingEstimate.Value(-2d,true,100),soc,ah,new ChargingEstimate.Value(95d,true,100));
        ChargingEstimate.Result r=ChargingEstimate.forScooter(baseline,soc,ah,-1,ChargeSessionStore.Charger.STOCK,c);
        check(r.learnedToLimit&&!r.learnedToFull,"Past charges to the limit, none to 100%");
        near(225,r.remainingMinutesToLimit,"Learned time from 50% to the 95% limit");
        near(217.5,r.remainingMinutesToFull,"Current-rate time to 100%, shorter than the time to the limit");
        Double full=ChargingEstimate.minutesToFullBesideLimit(r,50d);
        check(full!=null&&full>r.remainingMinutesToLimit,"The tile's time to 100% is longer than its time to the limit: "+full+" vs "+r.remainingMinutesToLimit);
        near(250,full,"The limit's 225 minutes plus 5% at the 5 minutes a percent learned to it");
        check(r.status.contains("Time to 100% uses the current rate."),"The estimate's own status names the current rate: "+r.status);
        String spoken=ChargingEstimate.statusBesideLimit(r,50d);
        check(!spoken.contains("current rate")&&spoken.contains("Personal estimate from 2 qualified charges.")
                &&spoken.contains("Time to 100% carries the time to the limit on at the rate past charges took over its last 5%."),
                "The 100% reading's status names the past charges' rate, not the current rate: "+spoken);
        near(5,r.limitRate,"Past charges' rate over 90% to 95%: five minutes a percent");
        // One definition across the level (review of #445): the larger of the current-rate time to 100% and the learned
        // rate carried on to 100%, so the reading never steps where the time to the limit passes the current-rate time
        // to 100% (it read 195 at 61%, 165 at 62%).
        Double previous=null;boolean limitLonger=false,fullLonger=false;
        for(int level=41;level<95;level++){
            ChargingEstimate.Value at=new ChargingEstimate.Value((double)level,true,100);
            ChargingEstimate.Result e=ChargingEstimate.forScooter(ChargingEstimate.calculate(on,new ChargingEstimate.Value(52d,true,100),new ChargingEstimate.Value(-2d,true,100),at,ah,new ChargingEstimate.Value(95d,true,100)),at,ah,-1,ChargeSessionStore.Charger.STOCK,c);
            check(e.learnedToLimit,"Learned to the limit at "+level+"%");
            double carried=e.remainingMinutesToLimit+5*5;
            if(e.remainingMinutesToLimit>e.remainingMinutesToFull)limitLonger=true;else fullLonger=true;
            Double reading=ChargingEstimate.minutesToFullBesideLimit(e,(double)level);
            near(Math.max(carried,e.remainingMinutesToFull),reading,"The larger of the two at "+level+"%");
            check(reading>=e.remainingMinutesToLimit,"Never shorter than the time to the limit at "+level+"%");
            check(previous==null||(reading<=previous&&previous-reading<=5.5),"No step between "+(level-1)+"% and "+level+"%: "+previous+" then "+reading);
            boolean named=e.status.contains("Time to 100% uses the current rate.");
            check(!named||ChargingEstimate.statusBesideLimit(e,(double)level).contains("current rate")==!(carried>e.remainingMinutesToFull),
                    "The status names the current rate only where it gave the reading, at "+level+"%");
            previous=reading;
        }
        check(limitLonger&&fullLonger,"The walk crosses where the time to the limit and the current-rate time to 100% meet");
        // Review of #445 at 6805913a: along a charge the 100% reading never rises. Past charges that slow down over
        // their last percents to the limit (5 minutes a percent to 90%, then 30): a rate taken from the level to the
        // limit rose there (284 at 89%, then 300 at 90%); past charges' rate over the last 5% does not.
        ChargeSessionStore slow=store();
        for(int n=0;n<2;n++)taperedSession(slow,40,90,95,300000,1800000);
        ChargeSessionStore.Curve tapered=curve(slow,"one",ChargeSessionStore.Charger.STOCK);
        previous=null;boolean carriedShown=false;
        for(int level=41;level<95;level++){
            ChargingEstimate.Value at=new ChargingEstimate.Value((double)level,true,100);
            ChargingEstimate.Result e=ChargingEstimate.forScooter(ChargingEstimate.calculate(on,new ChargingEstimate.Value(52d,true,100),new ChargingEstimate.Value(-2d,true,100),at,ah,new ChargingEstimate.Value(95d,true,100)),at,ah,-1,ChargeSessionStore.Charger.STOCK,tapered);
            check(e.learnedToLimit&&!e.learnedToFull,"Slowing past charges: learned to the limit at "+level+"%");
            near(30,e.limitRate,"Slowing past charges' rate over their last 5%, at "+level+"%");
            Double reading=ChargingEstimate.minutesToFullBesideLimit(e,(double)level);
            near(Math.max(e.remainingMinutesToLimit+5*30,e.remainingMinutesToFull),reading,"Slowing past charges: the larger of the two at "+level+"%");
            if(reading>e.remainingMinutesToFull)carriedShown=true;
            check(previous==null||reading<=previous,"Slowing past charges: the 100% reading never rises, "+(level-1)+"% "+previous+" then "+level+"% "+reading);
            previous=reading;
        }
        check(carriedShown,"Slowing past charges: the carried time is shown");
        // Without the battery level the learned rate is unknown: the bound is the time to the limit, status unchanged.
        near(225,ChargingEstimate.minutesToFullBesideLimit(r,null),"No battery level: bounded by the time to the limit");
        near(225,ChargingEstimate.minutesToFullBesideLimit(r,95d),"A level at the limit has no rate to it: bounded by the time to the limit");
        check(r.status.equals(ChargingEstimate.statusBesideLimit(r,null)),"No battery level: the estimate's own status");
        // Every other case is the estimate's own time to 100%, unchanged.
        ChargingEstimate.Result ordinary=ChargingEstimate.calculate(on,new ChargingEstimate.Value(52d,true,100),new ChargingEstimate.Value(-2d,true,100),soc,ah,new ChargingEstimate.Value(80d,true,100));
        near(ordinary.remainingMinutesToFull,ChargingEstimate.minutesToFullBesideLimit(ordinary,50d),"A time to the limit already shorter leaves 100% alone");
        check(ordinary.status.equals(ChargingEstimate.statusBesideLimit(ordinary,50d)),"A time to the limit already shorter keeps its status");
        ChargingEstimate.Result none=ChargingEstimate.calculate(on,new ChargingEstimate.Value(52d,true,100),new ChargingEstimate.Value(-2d,true,100),soc,ah,new ChargingEstimate.Value(100d,true,100));
        near(none.remainingMinutesToFull,ChargingEstimate.minutesToFullBesideLimit(none,50d),"No limit below 100%: the estimate's own time");
        check(ChargingEstimate.minutesToFullBesideLimit(null,50d)==null&&ChargingEstimate.statusBesideLimit(null,50d)==null,"No estimate, no time");
        // The estimate's own fields, which the notification, Charge done by and the single tile read, are untouched.
        near(225,r.remainingMinutesToLimit,"The time to the limit is unchanged");near(217.5,r.remainingMinutesToFull,"The estimate's time to 100% is unchanged");
    }

    // ---- Recovery's end marker never joins a torn last line (2.0.8, A4) ----
    /** A recording a process death left open after two samples, its journal rewritten as `tail` makes it; the folder. */
    static File interrupted(java.util.function.UnaryOperator<String> tail)throws Exception{
        File dir=Files.createTempDirectory("charge-torn-").toFile();ChargeSessionStore store=new ChargeSessionStore(dir);
        store.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        check(store.sample(frame(MONO,50))&&store.sample(frame(MONO+10000,51)),"fixture: two samples");
        File active=dir.listFiles()[0];check(active.getName().endsWith(".active"),"fixture: the journal is open");
        String text=new String(Files.readAllBytes(active.toPath()),StandardCharsets.UTF_8);
        check(text.endsWith("\n"),"fixture: a whole journal ends with a newline");
        Files.write(active.toPath(),tail.apply(text).getBytes(StandardCharsets.UTF_8));
        return dir;
    }
    static String journal(File dir)throws Exception{File[] files=dir.listFiles();check(files.length==1,"one journal");return new String(Files.readAllBytes(files[0].toPath()),StandardCharsets.UTF_8);}
    static void recoveryEndsATornTailOnItsOwnLine()throws Exception{
        // A torn row: the second sample cut short, no newline. One torn line makes the whole recording unreadable, so it goes.
        File dir=interrupted(t->t.substring(0,t.length()-12));
        List<ChargeSessionStore.HistorySession> got=new ChargeSessionStore(dir).recordings("one");
        check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.INTERRUPTED&&got.get(0).points.size()==1,"Torn sample at recovery: dropped, and the recording ends INTERRUPTED");
        check(journal(dir).endsWith("\nend,INTERRUPTED\n")&&journal(dir).split("\n").length==3,"Torn sample at recovery: the end marker is a line of its own");
        // No newline at the end of a whole row: it is kept, and the marker starts on the next line.
        dir=interrupted(t->t.substring(0,t.length()-1));
        got=new ChargeSessionStore(dir).recordings("one");
        check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.INTERRUPTED&&got.get(0).points.size()==2,"Whole last row without a newline: kept, the marker on the next line");
        // A clean journal: only the marker is added.
        String[] clean=new String[1];
        dir=interrupted(t->clean[0]=t);
        got=new ChargeSessionStore(dir).recordings("one");
        check(got.size()==1&&got.get(0).points.size()==2&&journal(dir).equals(clean[0]+"end,INTERRUPTED\n"),"Clean journal: unchanged, then the marker");
        // A stop's end line cut short: it goes, and the recording ends INTERRUPTED (it was unreadable before).
        dir=interrupted(t->t+"end,COMPL");
        got=new ChargeSessionStore(dir).recordings("one");
        check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.INTERRUPTED&&got.get(0).points.size()==2&&!journal(dir).contains("COMPL"),"A torn end line is replaced");
        // A stop's whole end line that lost its newline keeps its reason, with no second end line.
        dir=interrupted(t->t+"end,COMPLETE");
        got=new ChargeSessionStore(dir).recordings("one");
        check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.COMPLETE&&!journal(dir).contains("INTERRUPTED"),"A whole end line keeps its reason");
        // No room for the newline (#958 r1 F01): the store still opens, and the whole end line keeps its reason.
        dir=interrupted(t->t+"end,COMPLETE");
        File locked=dir.listFiles()[0];
        if(locked.setWritable(false)&&!locked.canWrite()){
            got=new ChargeSessionStore(dir).recordings("one");
            check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.COMPLETE,"A newline that can't be written doesn't stop the store opening");
            for(File f:dir.listFiles())f.setWritable(true);
        }else System.out.println("ChargeSessionStoreTest: read-only files are writable here (root?); the failing-newline case was not run");
        // Only a torn header: nothing to repair; the bytes stay, ended, and recovery goes on.
        dir=interrupted(t->"charge-v2,one,STO");
        new ChargeSessionStore(dir);
        check(journal(dir).equals("charge-v2,one,STO\nend,INTERRUPTED\n"),"A journal with no whole line is only ended");
    }
    // ---- A stop's end marker never joins a torn last line either (recordings follow-up, 2.0.8) ----
    /** A running recording after two samples (and a schedule pause when paused), its journal then rewritten as `tail` makes it, as a failed write leaves it. */
    static Object[] running(boolean paused,java.util.function.UnaryOperator<String> tail)throws Exception{
        File dir=Files.createTempDirectory("charge-stop-torn-").toFile();ChargeSessionStore store=new ChargeSessionStore(dir);
        store.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        check(store.sample(frame(MONO,50))&&store.sample(frame(MONO+10000,51)),"fixture: two samples");
        if(paused){store.pause(WALL+20000,MONO+20000);check(store.paused(),"fixture: paused");}
        File active=dir.listFiles()[0];
        String text=new String(Files.readAllBytes(active.toPath()),StandardCharsets.UTF_8);
        Files.write(active.toPath(),tail.apply(text).getBytes(StandardCharsets.UTF_8));
        return new Object[]{dir,store};
    }
    static void stopEndsATornTailOnItsOwnLine()throws Exception{
        // A sample cut short (the service stops with ERROR when a write fails): the half row goes, the end marker is its own line.
        Object[] r=running(false,t->t.substring(0,t.length()-12));
        check(((ChargeSessionStore)r[1]).stop(ChargeSessionStore.Stop.ERROR),"Torn sample at the stop: the recording is saved");
        List<ChargeSessionStore.HistorySession> got=((ChargeSessionStore)r[1]).recordings("one");
        check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.ERROR&&got.get(0).points.size()==1,"Torn sample at the stop: dropped, and the recording keeps its reason");
        check(journal((File)r[0]).endsWith("\nend,ERROR\n")&&journal((File)r[0]).split("\n").length==3,"Torn sample at the stop: the end marker is a line of its own");
        check(new ChargeSessionStore((File)r[0]).recordings("one").get(0).stop==ChargeSessionStore.Stop.ERROR,"Torn sample at the stop: the next start reads it as saved");
        // A whole row that lost only its newline: kept, the marker on the next line.
        r=running(false,t->t.substring(0,t.length()-1));
        ((ChargeSessionStore)r[1]).stop(ChargeSessionStore.Stop.STOPPED);
        got=((ChargeSessionStore)r[1]).recordings("one");
        check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.STOPPED&&got.get(0).points.size()==2,"Whole last row without a newline at the stop: kept");
        // A schedule pause line that lost its newline: kept, and the stop's closing pause line and end marker follow on their own lines.
        r=running(true,t->t.substring(0,t.length()-1));
        ((ChargeSessionStore)r[1]).stop(ChargeSessionStore.Stop.STOPPED);
        got=((ChargeSessionStore)r[1]).recordings("one");
        check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.STOPPED&&got.get(0).points.size()==2&&journal((File)r[0]).contains(",1\np,")
                &&!((ChargeSessionStore)r[1]).paused(),"Paused, pause line without its newline: kept, the closing pause line and the marker on their own lines");
        // A clean journal: only the marker is added.
        String[] clean=new String[1];
        r=running(false,t->clean[0]=t);
        ((ChargeSessionStore)r[1]).stop(ChargeSessionStore.Stop.STOPPED);
        check(journal((File)r[0]).equals(clean[0]+"end,STOPPED\n"),"Clean journal at the stop: unchanged, then the marker");
        // No room even for the newline: the stop fails before writing, the journal stays open, and the next start ends it.
        r=running(false,t->t.substring(0,t.length()-1));
        File open=((File)r[0]).listFiles()[0];
        if(open.setWritable(false)&&!open.canWrite()){
            boolean failed=false;
            try{((ChargeSessionStore)r[1]).stop(ChargeSessionStore.Stop.STOPPED);}catch(IOException expected){failed=true;}
            check(failed&&open.exists()&&open.getName().endsWith(".active")&&!journal((File)r[0]).contains("end,")&&!((ChargeSessionStore)r[1]).active(),
                    "No room at the stop: it fails before any end marker, and the journal stays open on disk");
            check(open.setWritable(true),"fixture: storage is back");
            got=new ChargeSessionStore((File)r[0]).recordings("one");
            check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.INTERRUPTED&&got.get(0).points.size()==2,"No room at the stop, then a restart: recovered, both samples kept");
        }else System.out.println("ChargeSessionStoreTest: read-only files are writable here (root?); the failing-stop case was not run");
    }
    /** A resume whose write failed after its line, losing only the newline (#985 r1 F02): the stop keeps that closing line and adds no second one. */
    static void stopAfterAResumeTornAtItsNewline()throws Exception{
        File dir=Files.createTempDirectory("charge-resume-torn-").toFile();ChargeSessionStore store=new ChargeSessionStore(dir);
        store.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        check(store.sample(frame(MONO,50))&&store.sample(frame(MONO+10000,51)),"fixture: two samples");
        store.pause(WALL+20000,MONO+20000);store.heartbeat(MONO+60000);
        File journal=dir.listFiles()[0];
        // What resume() leaves when its append throws after the line: the store is still paused.
        try(FileOutputStream out=new FileOutputStream(journal,true)){out.write(("p,"+(WALL+90000)+","+(MONO+90000)+",0").getBytes(StandardCharsets.UTF_8));}
        check(store.paused(),"fixture: the store still thinks it's paused");
        check(store.stop(ChargeSessionStore.Stop.ERROR),"Resume torn at its newline: the recording is saved");
        String text=journal(dir);int closing=0;for(String line:text.split("\n"))if(line.startsWith("p,")&&line.endsWith(",0"))closing++;
        check(closing==1&&text.endsWith(",0\nend,ERROR\n"),"Resume torn at its newline: one closing pause line, then the end marker");
        List<ChargeSessionStore.HistorySession> got=store.recordings("one");
        check(got.size()==1&&got.get(0).stop==ChargeSessionStore.Stop.ERROR&&got.get(0).points.size()==2,"Resume torn at its newline: the charge is listed with both samples");
        check(new ChargeSessionStore(dir).recordings("one").size()==1,"Resume torn at its newline: listed after a restart");
    }
    public static void main(String[] args)throws Exception{
        stopAfterAResumeTornAtItsNewline();
        recoveryEndsATornTailOnItsOwnLine();
        stopEndsATornTailOnItsOwnLine();
        gaugeChargeCheck();
        tilePairOrder();
        ChargeSessionStore a=store();
        session(a,"one",ChargeSessionStore.Charger.STOCK,40,100,60000,false,false);
        ChargeSessionStore.Curve first=curve(a,"one",ChargeSessionStore.Charger.STOCK);
        check(first!=null&&first.qualifiedSessions==1&&first.estimate(50,100)==null,"One session cannot claim learned ETA");
        session(a,"one",ChargeSessionStore.Charger.STOCK,40,100,120000,false,false);
        ChargeSessionStore.Curve learned=curve(a,"one",ChargeSessionStore.Charger.STOCK);
        near(75,learned.estimate(50,100).minutes,"Independent session curves averaged");
        near(14.25,learned.estimate(50.5,60).minutes,"Partial starting interval");
        check(learned.estimate(40,100)==null,"Unobserved initial partial interval not invented");
        check(learned.estimate(50,100).sessions==2,"At least two distinct sessions per interval");
        session(a,"one",ChargeSessionStore.Charger.HIGH_SPEED,40,100,60000,false,false);
        check(curve(a,"one",ChargeSessionStore.Charger.HIGH_SPEED).estimate(50,100)==null,"Charger models are isolated");
        session(a,"two",ChargeSessionStore.Charger.STOCK,40,100,60000,false,false);
        check(curve(a,"two",ChargeSessionStore.Charger.STOCK).estimate(50,100)==null,"Profile models are isolated");
        ChargeSessionStore partial=store();for(int n=0;n<2;n++)session(partial,"one",ChargeSessionStore.Charger.STOCK,40,80,60000,false,false);
        ChargeSessionStore.Curve p=curve(partial,"one",ChargeSessionStore.Charger.STOCK);
        check(p.estimate(50,100)==null,"Missing taper does not become a full-charge estimate");near(30,p.estimate(50,80).minutes,"Covered cutoff still learned");
        ChargingEstimate.Value live=new ChargingEstimate.Value(1d,true,100);
        ChargingEstimate.Result baseline=ChargingEstimate.calculate(live,new ChargingEstimate.Value(52d,true,100),new ChargingEstimate.Value(-2d,true,100),new ChargingEstimate.Value(50d,true,100),new ChargingEstimate.Value(14.5,true,100),new ChargingEstimate.Value(80d,true,100));
        ChargingEstimate.Result adjusted=ChargingEstimate.withObservedCurve(baseline,new ChargingEstimate.Value(50d,true,100),p);
        check(adjusted.learnedToLimit&&!adjusted.learnedToFull&&adjusted.learnedSessions==2,"Result exposes mixed estimate sources");near(30,adjusted.remainingMinutesToLimit,"Learned cutoff replaces baseline");near(217.5,adjusted.remainingMinutesToFull,"Current-rate fallback retained for uncovered taper");
        check(adjusted.status.contains("taper")&&adjusted.status.contains("stock"),"Fallback and selected charger are explained");
        check("From 2 past charges".equals(adjusted.label),"Short label names the learned source: "+adjusted.label);
        check(adjusted.labelMsg.id()==T.CHARGING_ESTIMATE_PAST_CHARGES&&adjusted.labelMsg.quantity()==2,"Short label is the past-charges plural for two charges");
        ChargingEstimate.Result unknownCutoff=ChargingEstimate.calculate(live,new ChargingEstimate.Value(52d,true,100),new ChargingEstimate.Value(-2d,true,100),new ChargingEstimate.Value(50d,true,100),new ChargingEstimate.Value(14.5,true,100),new ChargingEstimate.Value(null,true,100));
        ChargingEstimate.Result learnedUnknown=ChargingEstimate.withObservedCurve(unknownCutoff,new ChargingEstimate.Value(50d,true,100),learned);
        check(learnedUnknown.learnedToFull&&learnedUnknown.remainingMinutesToLimit==null,"Legacy learned full ETA with unknown cutoff preserves null instead of unboxing it");
        ChargingEstimate.Result stale=ChargingEstimate.calculate(live,new ChargingEstimate.Value(52d,true,100),new ChargingEstimate.Value(-2d,false,100),new ChargingEstimate.Value(50d,true,100),new ChargingEstimate.Value(14.5,true,100),new ChargingEstimate.Value(80d,true,100));
        check(ChargingEstimate.withObservedCurve(stale,new ChargingEstimate.Value(50d,true,100),learned).inputWatts==null,"Learning cannot bypass paired fresh electrical gate");
        ChargeSessionStore bad=store();bad.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        check(bad.sample(frame(MONO,50)),"Fresh initial sample accepted");
        check(!bad.sample(frame(MONO,50)),"Duplicate source frame ignored");
        for(ChargeSessionStore.Frame f:Arrays.asList(
                new ChargeSessionStore.Frame(WALL,MONO+10000,value(1d,MONO),value(50d,MONO+10000),value(52d,MONO+10000),value(-2d,MONO+10000),null),
                new ChargeSessionStore.Frame(WALL,MONO+10000,value(1d,MONO+10000),value(50d,MONO+10000),value(52d,MONO+10000),value(-2d,MONO+9999),null),
                new ChargeSessionStore.Frame(WALL,MONO+10000,value(1d,MONO+10000),value(50d,MONO+10000),new ChargeSessionStore.Value(52d,MONO+10000,-1),value(-2d,MONO+10000),null),
                frame(MONO+10000,Double.NaN),frame(MONO+10000,101)))check(!bad.sample(f),"Stale, unpaired, synthetic or invalid sample rejected");
        check(!bad.sample(new ChargeSessionStore.Frame(WALL,MONO+10000,value(1d,MONO+10000),value(50d,MONO+10000),value(52d,MONO+10000),value(-20d,MONO+10000),null)),"Electrical spike excluded");
        bad.stop(ChargeSessionStore.Stop.STOPPED);check(bad.snapshot().curves.isEmpty(),"Short session excluded");
        ChargeSessionStore gap=store();for(int n=0;n<2;n++)session(gap,"one",ChargeSessionStore.Charger.STOCK,40,80,60000,true,false);
        check(curve(gap,"one",ChargeSessionStore.Charger.STOCK).estimate(44,47)==null,"Gap-crossing interval excluded");
        ChargeSessionStore rollback=store();for(int n=0;n<2;n++)session(rollback,"one",ChargeSessionStore.Charger.STOCK,40,80,60000,false,true);
        check(curve(rollback,"one",ChargeSessionStore.Charger.STOCK).estimate(46,49)==null,"Rollback intervals excluded");
        ChargeSessionStore disagreement=store();session(disagreement,"one",ChargeSessionStore.Charger.STOCK,40,60,60000,false,false);session(disagreement,"one",ChargeSessionStore.Charger.STOCK,40,60,180000,false,false);
        check(curve(disagreement,"one",ChargeSessionStore.Charger.STOCK).estimate(50,60)==null,"Two strongly disagreeing curves remain unknown");
        File dir=Files.createTempDirectory("charge-recovery-").toFile();ChargeSessionStore crash=new ChargeSessionStore(dir);crash.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);crash.sample(frame(MONO,50));
        ChargeSessionStore recovered=new ChargeSessionStore(dir);check(!recovered.active()&&recovered.snapshot().sessions==1&&recovered.snapshot().curves.isEmpty(),"Process restart finalizes but excludes interrupted capture");
        File sessionFile=dir.listFiles()[0];try(FileOutputStream out=new FileOutputStream(sessionFile,true)){out.write("s,broken".getBytes(StandardCharsets.UTF_8));}
        check(recovered.snapshot().sessions==0,"Trailing truncated data fails closed");
        ChargeSessionStore bounded=new ChargeSessionStore(dir,null,20,ChargeSessionStore.BUDGET_BYTES);
        for(int i=0;i<25;i++){bounded.start("one",ChargeSessionStore.Charger.STOCK,WALL+i,MONO+i);bounded.stop(ChargeSessionStore.Stop.STOPPED);}
        check(dir.listFiles().length<=20,"Session retention is bounded");
        recovered.clear("one");check(recovered.snapshot().sessions==0,"Per-profile clear removes recordings");
        ChargeSessionStore cadence=store();cadence.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        check(cadence.sample(frame(MONO,50)),"Cadence fixture initial sample");
        check(!cadence.sample(frame(MONO+5000,50))&&cadence.sampleCount()==1,"Samples are bounded to ten-second cadence");
        check(cadence.sample(frame(MONO+10000,50))&&cadence.sampleCount()==2,"Ten-second boundary accepted");
        check(!cadence.sample(frame(MONO+ChargeSessionStore.MAX_SESSION_MS+1,51))&&!cadence.active(),"Eighteen-hour capture limit stops journal");
        ChargeSessionStore.Frame mismatched=new ChargeSessionStore.Frame(WALL,MONO,value(1d,MONO),value(50d,MONO),value(52d,MONO),new ChargeSessionStore.Value(-2d,MONO,0x70),null);
        check(!mismatched.usable(),"Matching times from different electrical opcodes rejected");
        check(ChargeSessionStore.fresh(value(1d,MONO),MONO+5000)&&!ChargeSessionStore.fresh(value(1d,MONO),MONO+5001),"Five-second freshness boundary");
        for(Double invalid:new Double[]{null,Double.NaN,Double.POSITIVE_INFINITY,Double.NEGATIVE_INFINITY})
            check(!ChargeSessionStore.fresh(value(invalid,MONO),MONO),"Invalid measurement rejected");
        for(long age:new long[]{-1,5001,10000})check(!ChargeSessionStore.fresh(value(1d,MONO),MONO+age),"Clock/freshness invalidity excluded");
        ChargeSessionStore outlier=store();session(outlier,"one",ChargeSessionStore.Charger.STOCK,40,60,60000,false,false);session(outlier,"one",ChargeSessionStore.Charger.STOCK,40,60,60000,false,false);session(outlier,"one",ChargeSessionStore.Charger.STOCK,40,60,600000,false,false);
        near(10,curve(outlier,"one",ChargeSessionStore.Charger.STOCK).estimate(50,60).minutes,"A divergent third curve does not skew two consistent sessions");
        ChargeSessionStore wallJump=store();
        for(int n=0;n<2;n++){
            wallJump.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
            for(long t=MONO;t<=MONO+2400000;t+=10000){ChargeSessionStore.Frame f=frame(t,40+(t-MONO)/60000);long wall=f.wall+(t>=MONO+300000?600000:0);
                wallJump.sample(new ChargeSessionStore.Frame(wall,f.mono,f.state,f.soc,f.voltage,f.current,f.temperature));}
            wallJump.stop(ChargeSessionStore.Stop.STOPPED);
        }
        check(curve(wallJump,"one",ChargeSessionStore.Charger.STOCK).estimate(44,46)==null,"Wall-clock jumps cannot bridge a learned interval");
        ChargeSessionStore tooSmall=store();for(int n=0;n<2;n++)session(tooSmall,"one",ChargeSessionStore.Charger.STOCK,40,50,60000,false,false);
        check(tooSmall.snapshot().curves.isEmpty(),"Ten-percent partial capture has fewer than ten complete observed intervals");
        ChargeSessionStore stopped=store();stopped.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);stopped.stop(ChargeSessionStore.Stop.PROCESS_ENDED);
        check(!stopped.sample(frame(MONO+10000,50))&&!stopped.active(),"A stopped journal cannot resume from later samples");
        ChargeSessionStore completed=store();
        for(int n=0;n<2;n++){
            completed.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
            for(long t=MONO;t<MONO+3600000;t+=10000)completed.sample(frame(t,40+(t-MONO)/60000));
            long t=MONO+3600000;
            ChargeSessionStore.Frame terminal=new ChargeSessionStore.Frame(WALL+t-MONO,t,value(0d,t),value(100d,t),value(52d,t),value(0d,t),value(23d,t));
            check(completed.sampleCompletion(terminal),"Final 100% packet retained when charging state and current drop to zero");
            completed.stop(ChargeSessionStore.Stop.COMPLETE);
        }
        near(1,curve(completed,"one",ChargeSessionStore.Charger.STOCK).estimate(99,100).minutes,"Two completed sessions retain the final taper interval");
        check(!completed.sampleCompletion(frame(MONO+10000,100)),"Completion samples cannot start or resume capture");
        ChargeSessionStore.Frame notComplete=new ChargeSessionStore.Frame(WALL,MONO,value(0d,MONO),value(99d,MONO),value(52d,MONO),value(0d,MONO),null);
        check(!notComplete.usableCompletion(),"Charging ended below 100 is not a completion sample");

        ChargeSessionStore stock=store();
        for(int n=0;n<2;n++)session(stock,"one",ChargeSessionStore.Charger.STOCK,40,100,180000,false,false,soc->2.75);
        ChargeSessionStore.Curve stockCurve=curve(stock,"one",ChargeSessionStore.Charger.STOCK);
        ChargingEstimate.Result faster=observed(stockCurve,60,5.5);
        near(14.5*.4/5.5*60,faster.remainingMinutesToFull,"Twice the training current keeps the review's approximately 63-minute live estimate");
        check(!faster.learnedToFull&&!faster.learnedToLimit&&faster.learnedSessions==0,"Mismatched power cannot claim a learned ETA");
        check(faster.status.contains("Live power differs")&&faster.status.contains("selected charger")&&!faster.status.contains("Observed average"),"Power mismatch is explicit without claiming charger identification");
        check("Charger mismatch · rate estimate".equals(faster.label),"Short label marks the mismatch as a rate estimate");
        ChargingEstimate.Result same=observed(stockCurve,60,2.75);
        near(120,same.remainingMinutesToFull,"Compatible stock power keeps the learned 120-minute curve");
        check(same.learnedToFull&&same.learnedSessions==2,"Two compatible stock sessions are reported");
        check(stockCurve.powerMatch(60,143*.65)==ChargeSessionStore.Curve.PowerMatch.MATCH&&stockCurve.powerMatch(60,143*1.35)==ChargeSessionStore.Curve.PowerMatch.MATCH,"Power tolerance includes the conservative 35 percent boundaries");
        check(stockCurve.powerMatch(60,143*.649)==ChargeSessionStore.Curve.PowerMatch.DIFFERENT&&stockCurve.powerMatch(60,143*1.351)==ChargeSessionStore.Curve.PowerMatch.DIFFERENT,"Power outside tolerance is rejected on either side");
        for(Double amps:new Double[]{null,Double.NaN,Double.POSITIVE_INFINITY,0d}){
            ChargingEstimate.Result missing=observed(stockCurve,60,amps);
            check(!missing.learnedToFull&&missing.remainingMinutesToFull==null,"Missing or insufficient live power cannot use a learned curve");
        }
        ChargeSessionStore tapered=store();
        for(int n=0;n<2;n++)session(tapered,"one",ChargeSessionStore.Charger.STOCK,40,100,180000,false,false,soc->Math.max(.5,2.75-.1125*Math.max(0,soc-80)));
        ChargeSessionStore.Curve taperCurve=curve(tapered,"one",ChargeSessionStore.Charger.STOCK);
        ChargingEstimate.Result taper=observed(taperCurve,90,1.625);
        near(30,taper.remainingMinutesToFull,"Taper compares with power observed at the same SOC, not bulk charging power");
        check(taper.learnedToFull,"Compatible taper remains a learned estimate");
        check(!observed(taperCurve,90,2.75).learnedToFull,"Bulk power at a recorded taper SOC falls back instead of misusing taper");
        ChargeSessionStore noPower=store();
        for(int n=0;n<2;n++)session(noPower,"one",ChargeSessionStore.Charger.STOCK,40,100,60000,false,false,soc->0);
        ChargingEstimate.Result unknown=observed(curve(noPower,"one",ChargeSessionStore.Charger.STOCK),60,2.75);
        check(!unknown.learnedToFull&&unknown.status.contains("lack consistent power"),"Time intervals without usable training power fail closed");
        near(estimate(60,2.75).remainingMinutesToFull,unknown.remainingMinutesToFull,"Missing training power preserves current-rate estimate");
        ChargeSessionStore mixedPower=store();
        session(mixedPower,"one",ChargeSessionStore.Charger.STOCK,40,100,180000,false,false,soc->2.75);
        session(mixedPower,"one",ChargeSessionStore.Charger.STOCK,40,100,180000,false,false,soc->5.5);
        check(!observed(curve(mixedPower,"one",ChargeSessionStore.Charger.STOCK),60,4.125).learnedToFull,"Disagreeing training power cannot establish an invented middle charger");
        check(observed(curve(completed,"one",ChargeSessionStore.Charger.STOCK),99,2d).learnedToFull,"Zero-current final packet does not dilute the 99 percent interval's charging power");

        ChargeSessionStore retained=new ChargeSessionStore(Files.createTempDirectory("charge-test-").toFile(),null,20,ChargeSessionStore.BUDGET_BYTES);
        for(int n=0;n<2;n++){
            session(retained,"one",ChargeSessionStore.Charger.HIGH_SPEED,40,60,60000,false,false);
            session(retained,"two",ChargeSessionStore.Charger.STOCK,40,60,60000,false,false);
        }
        for(int n=0;n<25;n++)session(retained,"one",ChargeSessionStore.Charger.STOCK,40,60,60000,false,false);
        check(curve(retained,"one",ChargeSessionStore.Charger.HIGH_SPEED).qualifiedSessions==2,"Frequent stock captures preserve a minority high-speed curve");
        check(curve(retained,"two",ChargeSessionStore.Charger.STOCK).qualifiedSessions==2,"Retention is fair across scooter profiles too");
        check(retained.snapshot().sessions==20,"Qualified capture retention stays globally bounded");
        for(int n=0;n<30;n++){
            retained.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
            retained.sample(frame(MONO,40));retained.stop(n%2==0?ChargeSessionStore.Stop.ERROR:ChargeSessionStore.Stop.STOPPED);
        }
        check(curve(retained,"one",ChargeSessionStore.Charger.HIGH_SPEED).estimate(50,60)!=null,"Failed and short capture floods preserve usable minority charger evidence");
        check(curve(retained,"two",ChargeSessionStore.Charger.STOCK).estimate(50,60)!=null,"Failed captures preserve minority profile evidence");
        check(curve(retained,"one",ChargeSessionStore.Charger.STOCK).qualifiedSessions==15,"Only the newest failed capture's place (it was just saved) reduces qualified data under a failed-capture flood");
        check(retained.snapshot().sessions==20&&retained.snapshot().bytes<=20*(ChargeSessionStore.MAX_FILE_BYTES+1024),"Retention retains both global file and byte bounds");
        ChargeSessionStore exports=store();
        exports.start("export_one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        exports.sample(frame(MONO,50));
        StringWriter blocked=new StringWriter();boolean refused=false;
        try{exports.exportJson("export_one",blocked);}catch(IllegalStateException expected){refused=true;}
        check(refused&&blocked.toString().isEmpty(),"Active export is refused before writing a partial JSON");
        exports.sample(new ChargeSessionStore.Frame(WALL+10000,MONO+10000,value(1d,MONO+10000),value(50d,MONO+10000),value(52d,MONO+10000),value(-2d,MONO+10000),null));
        exports.stop(ChargeSessionStore.Stop.DISCONNECTED);
        exports.start("other_profile",ChargeSessionStore.Charger.HIGH_SPEED,WALL,MONO);exports.sample(frame(MONO,80));exports.stop(ChargeSessionStore.Stop.STOPPED);
        StringWriter json=new StringWriter();check(exports.exportJson("export_one",json)==1,"Only the selected scooter is exported");
        String output=json.toString();
        check(output.contains("\"format\":\"navee-charge-recordings-v1\"")&&output.contains("\"charger_selection\":\"manual\""),"Export schema and manual charger label explicit");
        check(output.contains("\"current_a\":-2.0")&&output.contains("\"power_w\":-104.0")&&output.contains("\"voltage_v\":52.0"),"Export keeps signed raw electrical data");
        check(output.contains("\"temperature_c\":null")&&output.contains("\"temperature_c\":23.0"),"Missing temperature stays null");
        check(output.contains("\"gap_before\":true")&&output.contains("\"gap_before\":false"),"Export preserves discontinuities");
        check(output.contains("\"stop_reason\":\"DISCONNECTED\"")&&output.contains("\"qualified_for_learning\":false"),"Incomplete capture remains exportable with status");
        check(!output.contains("other_profile")&&!output.contains("owner_identity"),"Export excludes unrelated profile and credentials");
        check(output.contains("\"started_wall_ms\":"+WALL)&&output.contains("\"elapsed_ms\":"+MONO),"Original clocks preserved");
        StringWriter empty=new StringWriter();check(exports.exportJson("missing",empty)==0&&empty.toString().endsWith("\"sessions\":[]}"),"No recordings is a valid empty document");
        ChargeSessionStore reconnected=store();
        reconnected.start("one",ChargeSessionStore.Charger.STOCK,WALL,MONO);
        reconnected.sample(frame(MONO,50));reconnected.sample(frame(MONO+10000,50));
        reconnected.markGap();
        ChargeSessionStore.Frame afterLoss=new ChargeSessionStore.Frame(WALL+50000,MONO+50000,value(1d,MONO+50000),value(54d,MONO+50000),value(56d,MONO+50000),value(-.2d,MONO+50000),null);
        check(reconnected.sample(afterLoss),"Recovery starts a new electrical baseline instead of rejecting legitimate changed power forever");
        reconnected.stop(ChargeSessionStore.Stop.STOPPED);
        StringWriter resumedJson=new StringWriter();reconnected.exportJson("one",resumedJson);
        check(resumedJson.toString().contains("\"battery_percent\":54.0,\"voltage_v\":56.0,\"current_a\":-0.2,\"power_w\":-11.200000000000001,\"temperature_c\":null,\"gap_before\":true"),"First post-loss sample keeps gap and real measurements");
        check(reconnected.snapshot().sessions==1,"Transient recovery remains one journal, not a second session");
        sustainedElectricalChanges();journals();schedulePause();chargerPause();
        System.out.println("ChargeSessionStore: "+checks+" checks passed");
    }
}
