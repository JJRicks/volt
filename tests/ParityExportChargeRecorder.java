package com.jjricks.volt;

import java.io.File;
import java.io.IOException;
import java.io.StringWriter;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * The iPhone parity kit's golden cases for charge recording (ios/Parity/charge-recorder-v1.json; ios/README.md, "Parity
 * kit"): ChargeSessionStore's running recording, its journal on disk, reading journals back, what a saved recording teaches,
 * the folder's recovery, rotation, history, export and learning snapshot. Every input is synthetic: generated charges
 * (a stock charge, a high-speed charge with a hot stretch, the scooter's own jump and a plug-in catch-up), the store's own
 * test sequences (spikes, gaps, pauses, relabels) and hand-made journals. Swift replays the same operations and must
 * write the same journal bytes, read Java's journals to the same facts and evidence, and learn the same curves.
 *
 * Recording ids are random in Java: the cases name each recording by the order it started ("r0", "r1", ...) plus the label
 * marks Volt keeps in the id (characters 14, 19 and 20).
 */
final class ParityExportChargeRecorder {
    private ParityExportChargeRecorder() {}

    static final long WALL = 1_800_000_000_000L, MONO = 1_000_000L;
    static final String PROFILE = "p-synthetic-1", OTHER = "p-synthetic-2";
    private static final List<String> JOURNALS = new ArrayList<String>(), JOURNAL_KEYS = new ArrayList<String>();

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportChargeRecorder.java")
                .key("covers").str("ChargeSessionStore: recording (start, samples, spikes, gaps, pauses, relabels, stop and the automatic keep "
                        + "rule), the journal format, reading journals, Facts, Session.evidence, FinishingCurve.from, usable steps, gauge charge, "
                        + "recovery, rotation, history, export and the learning snapshot; ChargeAutoRecordPolicy");
        JOURNALS.clear();JOURNAL_KEYS.clear();
        out.key("recorder").open('[');
        recorder(out);
        out.close(']');
        out.key("journals").open('[');
        journals(out);
        out.close(']');
        out.key("libraries").open('[');
        libraries(out);
        out.close(']');
        out.key("policy").open('[');
        policy(out);
        out.close(']');
        out.key("rules").open('[');
        rules(out);
        out.close(']');
        out.close('}');
        return out.toString();
    }

    // ------------------------------------------------------------------------------------------------ recorder runs

    /** One recording run: a store in a fresh folder, each operation with its result and the store's state after it. */
    static final class Run {
        final File dir;final ChargeSessionStore store;final ParityExport.Json out;final Map<String,String> names=new LinkedHashMap<String,String>();
        final String runName;
        Run(ParityExport.Json out,String name,boolean automaticRules)throws IOException{
            this.out=out;runName=name;dir=Files.createTempDirectory("charge-parity").toFile();
            store=new ChargeSessionStore(dir,automaticRules?ChargeAutoRecordPolicy.RULES:null);
            out.open('{').key("name").str(name).key("rules").str(automaticRules?"auto":"keepAll").key("ops").open('[');
        }
        ParityExport.Json op(String kind)throws IOException{flush();out.open('{').key("op").str(kind);return out;}
        /** Generated frames, compactly: "s|c,offset,wallShift,state,soc,volts,amps,temperature,estimate" (Double.toString text). */
        final List<String> batch=new ArrayList<String>();final StringBuilder results=new StringBuilder();
        void quiet(long offset,long wallShift,double state,double soc,double volts,double amps,Double temperature,ChargeSessionStore.Estimate e,boolean completion)throws IOException{
            ChargeSessionStore.Frame f=ParityExportChargeRecorder.frame(offset,wallShift,state,soc,volts,amps,temperature);
            batch.add((completion?"c":"s")+","+offset+","+wallShift+","+state+","+soc+","+volts+","+amps+","+(temperature==null?"":temperature.toString())+","+compact(e));
            results.append(completion?(store.sampleCompletion(f,e)?'1':'0'):(store.sample(f,e)?'1':'0'));
        }
        static String compact(ChargeSessionStore.Estimate e){
            if(e==null)return "-";
            return e.version+"|"+s(e.remainingMinutesToFull)+"|"+s(e.remainingMinutesToLimit)+"|"+s(e.targetPercent)+"|"+(e.fullSource==null?"":e.fullSource.name())
                    +"|"+(e.limitSource==null?"":e.limitSource.name())+"|"+e.learnedSessions;
        }
        static String s(Double v){return v==null?"":v.toString();}
        void flush()throws IOException{
            if(batch.isEmpty())return;
            out.open('{').key("op").str("batch").key("frames").open('[');for(String line:batch)out.str(line);out.close(']');
            batch.clear();String r=results.toString();results.setLength(0);after(r);
        }
        void after(String result)throws IOException{
            out.key("expect").str(result).key("samples").num(store.sampleCount()).key("lastFresh").num(store.lastFreshMono())
                    .key("active").bool(store.active()).key("paused").bool(store.paused()).key("chargerPaused").bool(store.chargerPaused())
                    .key("source").str(String.valueOf(store.labelSource())).key("automatic").bool(store.automatic()).key("files").str(listing());
            out.close('}');
        }
        String norm(String file){
            String id=file.substring(0,36),key=id.substring(0,8);
            if(!names.containsKey(key))names.put(key,"r"+names.size());
            boolean audit=id.charAt(19)>='0'&&id.charAt(19)<='2';
            return names.get(key)+":"+id.charAt(14)+(audit?""+id.charAt(19)+id.charAt(20):"xx")+file.substring(36);
        }
        String listing(){
            String[] items=dir.list();Arrays.sort(items);List<String> result=new ArrayList<String>();
            for(String item:items)result.add(norm(item));
            java.util.Collections.sort(result);return String.join(" ",result);
        }
        void end()throws IOException{
            flush();out.close(']').key("contents").open('[');
            String[] items=dir.list();Arrays.sort(items);List<String[]> files=new ArrayList<String[]>();
            for(String item:items)files.add(new String[]{norm(item),new String(Files.readAllBytes(new File(dir,item).toPath()),StandardCharsets.UTF_8)});
            files.sort((a,b)->a[0].compareTo(b[0]));
            for(String[] file:files){
                out.open('{').key("name").str(file[0]).key("expect").str(file[1]).close('}');
                if(file[0].endsWith(".csv")){JOURNALS.add(file[1]);JOURNAL_KEYS.add(runName+"/"+file[0]);}
            }
            out.close(']').close('}');
            for(File file:dir.listFiles())file.delete();dir.delete();
        }
        void frame(ChargeSessionStore.Frame f){
            out.key("frame").open('{').key("wall").num(f.wall).key("mono").num(f.mono);
            value("state",f.state);value("soc",f.soc);value("voltage",f.voltage);value("current",f.current);value("temperature",f.temperature);
            out.close('}');
        }
        private void value(String key,ChargeSessionStore.Value v){
            out.key(key);if(v==null){out.nul();return;}
            out.open('{').key("mono").num(v.mono).key("source").num(v.source).key("value");
            if(v.value==null)out.nul();else out.dbl(v.value);out.close('}');
        }
        boolean sample(ChargeSessionStore.Frame f,ChargeSessionStore.Estimate e,boolean completion)throws IOException{
            op(completion?"sampleCompletion":"sample");frame(f);estimate(e);
            boolean r=completion?store.sampleCompletion(f,e):store.sample(f,e);after(String.valueOf(r));return r;
        }
        private void estimate(ChargeSessionStore.Estimate e){
            out.key("estimate");if(e==null){out.nul();return;}
            out.open('{').key("version").str(e.version);
            opt("full",e.remainingMinutesToFull);opt("limit",e.remainingMinutesToLimit);opt("target",e.targetPercent);
            out.key("fullSource").str(String.valueOf(e.fullSource)).key("limitSource").str(String.valueOf(e.limitSource)).key("sessions").num(e.learnedSessions).close('}');
        }
        private void opt(String key,Double v){out.key(key);if(v==null)out.nul();else out.dbl(v);}
        void start(String profile,ChargeSessionStore.Charger charger,long wall,long mono)throws IOException{
            op("start").key("profile").str(profile).key("charger").str(charger.name()).key("wall").num(wall).key("mono").num(mono);
            String r;try{store.start(profile,charger,wall,mono);r="ok";}catch(RuntimeException|IOException e){r="throws";}after(r);
        }
        void startAutomatic(String profile,ChargeSessionStore.Charger charger,ChargeSessionStore.LabelSource source,boolean audit,
                ChargeSessionStore.Charger setting,ChargeSessionStore.Charger detected,boolean baseline,long wall,long mono)throws IOException{
            op("startAutomatic").key("profile").str(profile).key("charger").str(charger.name()).key("source").str(source.name()).key("audit").bool(audit)
                    .key("setting").str(String.valueOf(setting)).key("detected").str(String.valueOf(detected)).key("baseline").bool(baseline)
                    .key("wall").num(wall).key("mono").num(mono);
            String r;
            try{if(audit)store.startAutomatic(profile,charger,source,setting,detected,baseline,wall,mono);else store.startAutomatic(profile,charger,source,wall,mono);r="ok";}
            catch(RuntimeException|IOException e){r="throws";}
            after(r);
        }
        void stop(ChargeSessionStore.Stop reason)throws IOException{op("stop").key("reason").str(reason.name());after(String.valueOf(store.stop(reason)));}
        void markGap()throws IOException{op("markGap");store.markGap();after("ok");}
        void pause(long wall,long mono)throws IOException{op("pause").key("wall").num(wall).key("mono").num(mono);store.pause(wall,mono);after("ok");}
        void resume(long wall,long mono)throws IOException{op("resume").key("wall").num(wall).key("mono").num(mono);store.resume(wall,mono);after("ok");}
        void heartbeat(long mono)throws IOException{op("heartbeat").key("mono").num(mono);store.heartbeat(mono);after("ok");}
        void chargerStopped(long wall,long mono,long max)throws IOException{
            op("chargerStopped").key("wall").num(wall).key("mono").num(mono).key("max").num(max);after(store.chargerStopped(wall,mono,max).name());
        }
        void holds(boolean scheduled,long mono)throws IOException{op("holdsSchedulePause").key("scheduled").bool(scheduled).key("mono").num(mono);after(String.valueOf(store.holdsSchedulePause(scheduled,mono)));}
        void relabel(ChargeSessionStore.Charger to,ChargeSessionStore.LabelSource source,boolean auditDetection)throws IOException{
            op("relabel").key("to").str(to.name()).key("source").str(source.name()).key("auditDetection").bool(auditDetection);
            after(String.valueOf(store.relabel(to,source,auditDetection)));
        }
        void noteDetected(ChargeSessionStore.Charger detected)throws IOException{op("noteDetected").key("detected").str(String.valueOf(detected));store.noteDetected(detected);after("ok");}
    }

    static ChargeSessionStore.Value value(Double v,long mono){return new ChargeSessionStore.Value(v,mono,0x72);}
    /** A frame of fresh paired readings at this offset from MONO (the wall clock may drift by wallShift). */
    static ChargeSessionStore.Frame frame(long offset,long wallShift,double state,double soc,double volts,double amps,Double temperature){
        long mono=MONO+offset;
        return new ChargeSessionStore.Frame(WALL+offset+wallShift,mono,value(state,mono),value(soc,mono),value(volts,mono),value(amps,mono),temperature==null?null:value(temperature,mono));
    }
    static ChargeSessionStore.Estimate estimate(int i){
        if(i%7==3)return null;
        if(i%5==0)return new ChargeSessionStore.Estimate("charge-estimate-v9",120.5-i*.25,i%2==0?60.25-i*.125:null,i%2==0?80d:null,ChargeSessionStore.Source.PERSONAL,ChargeSessionStore.Source.STOCK_REFERENCE,i%23);
        return ChargingEstimate.recordingSnapshot(null);
    }

    /**
     * A synthetic charge from `from`% to `to`%: frames every `poll` ms, minutes per percent from `minutes`, the pack voltage
     * rising with the level, current constant in bulk then tapering, temperature from `temperature`. Returns the end offset.
     */
    interface Shape { double minutes(int percent); }
    interface Heat { Double celsius(int percent); }
    static long charge(Run run,long offset,int from,int to,long poll,double bulkAmps,Shape minutes,Heat heat,boolean completion)throws IOException{
        return charge(run,offset,from,to,poll,bulkAmps,85,minutes,heat,completion);
    }
    static long charge(Run run,long offset,int from,int to,long poll,double bulkAmps,int taperFrom,Shape minutes,Heat heat,boolean completion)throws IOException{
        int n=0;
        for(int percent=from;percent<to;percent++){
            long span=Math.round(minutes.minutes(percent)*60000);
            for(long t=0;t<span;t+=poll){
                double volts=Math.round((46+percent*0.075+t/(double)span*0.07)*100)/100d;
                double amps=-Math.round((percent<taperFrom?bulkAmps:bulkAmps*Math.max(.15,1-(percent-taperFrom)*.06))*100)/100d;
                run.quiet(offset+t,0,1,percent,volts,amps,heat.celsius(percent),estimate(n++),false);
            }
            offset+=span;
        }
        run.quiet(offset,0,completion?0:1,to,Math.round((46+to*0.075)*100)/100d,completion?-0.2:-bulkAmps,heat.celsius(to),estimate(n),completion);
        return offset;
    }

    private static void recorder(ParityExport.Json out)throws Exception{
        ChargeSessionStore.Charger STOCK=ChargeSessionStore.Charger.STOCK,FAST=ChargeSessionStore.Charger.HIGH_SPEED;
        // 1. A whole stock charge, 20% to 100%, manual, polled every 5 s (the 10 s sample interval keeps every other frame).
        for(int k=0;k<3;k++){
            Run run=new Run(out,"stock charge "+k,true);
            run.start(PROFILE,STOCK,WALL+(k*7L),MONO);
            final int kk=k;
            charge(run,0,k==2?60:45,100,5000,1.98+k*.01,p->p<85?1.6+kk*.05:1.6+(p-85)*.32,p->23d+(p%5)*.25,true);
            run.stop(ChargeSessionStore.Stop.COMPLETE);
            run.end();
        }
        // 2. A high-speed charge: a plug-in catch-up (37-40% in under two minutes), a hot stretch above 38 C, and the
        //    scooter's own jump (84% to 95% in a few minutes at unchanged current).
        for(int k=0;k<2;k++){
            Run run=new Run(out,"fast charge "+k,false);
            run.start(PROFILE,FAST,WALL,MONO);
            final int kk=k;
            charge(run,0,37,100,5000,6.5,95,p->p<40?.55:p<84?(kk==0?1.8:1.85):p<95?(20000+kk*1000)/60000d:1.6+(p-95)*.5,p->p>=55&&p<62+kk?39.5:30d,true);
            run.stop(ChargeSessionStore.Stop.COMPLETE);
            run.end();
        }
        // 3. The store's spike and confirmation sequences (ChargeSessionStoreTest.sustainedElectricalChanges).
        {
            Run run=new Run(out,"spikes",false);
            run.start(PROFILE,FAST,WALL,MONO);
            run.sample(frame(0,0,1,73,51.398,-1.98,23d),null,false);
            for(long t:new long[]{10000,20000,30000,40000})run.sample(frame(t,0,1,73,53,-400d/53,23d),null,false);
            run.sample(frame(881866,0,1,84,53.949,-5.65,23d),null,false);
            run.sample(frame(891866,0,1,84,53.949,-1.65,23d),null,false);
            run.sample(frame(901866,0,1,84,57.5,-1.65,23d),null,false);
            run.sample(frame(911866,0,1,84,57.5,-1.65,23d),null,false);
            run.sample(frame(921866,0,1,84,57.5,-1.65,23d),null,false);
            run.markGap();
            run.sample(frame(931866,0,1,85,53,-7.5,23d),null,false);
            // Stale state, a mismatched pair, out-of-range readings: rejected, a gap.
            ChargeSessionStore.Frame good=frame(941866,0,1,85,53,-7.5,null);
            run.sample(new ChargeSessionStore.Frame(good.wall,good.mono,value(1d,MONO),good.soc,good.voltage,good.current,null),null,false);
            run.sample(new ChargeSessionStore.Frame(good.wall,good.mono,good.state,good.soc,good.voltage,value(-7.5,good.mono-1),null),null,false);
            run.sample(frame(951866,0,1,85,53,-31,null),null,false);
            run.sample(frame(961866,0,1,101,53,-7.5,null),null,false);
            run.sample(frame(971866,0,1,85,53,-7.5,150d),null,false);
            run.sample(frame(981866,0,1,84,53,-7.5,-41d),null,false);
            run.sample(frame(991866,5000,1,86,53.1,-7.5,22.5),null,false);
            run.sample(frame(1001866,0,0,86,53.1,-7.5,22.5),null,false);
            run.sample(frame(1011866,0,1,88,53.1,-7.5,22.5),null,false);
            run.sample(frame(1021866,0,1,100,53.2,-0.5,22.5),null,true);
            run.sample(frame(1031866,0,0,100,53.2,-0.1,22.5),null,true);
            run.stop(ChargeSessionStore.Stop.COMPLETE);
            run.end();
        }
        // 4. Pauses: a schedule pause and its grace, a charger pause that waits then ends, a stop inside a pause, the pause limit.
        {
            Run run=new Run(out,"pauses",false);
            run.start(PROFILE,STOCK,WALL,MONO);
            run.sample(frame(0,0,1,50,50,-2,20d),null,false);
            run.sample(frame(10000,0,1,50,50,-2,20d),null,false);
            run.holds(true,MONO+15000);
            run.pause(WALL+20000,MONO+20000);
            run.heartbeat(MONO+60000);run.heartbeat(MONO+50000);
            run.holds(false,MONO+100000);run.holds(false,MONO+200000);
            run.resume(WALL+300000,MONO+300000);
            run.sample(frame(310000,0,1,50,50,-2,20d),null,false);
            run.chargerStopped(WALL+320000,MONO+320000,120000);
            run.chargerStopped(WALL+330000,MONO+330000,120000);
            run.chargerStopped(WALL+440000,MONO+440000,120000);
            run.resume(WALL+450000,MONO+450000);
            run.sample(frame(460000,0,1,51,50,-2,20d),null,false);
            run.pause(WALL+470000,MONO+470000);
            run.heartbeat(MONO+530000);
            run.stop(ChargeSessionStore.Stop.STOPPED);
            run.end();
            Run limit=new Run(out,"pause limit",false);
            limit.start(OTHER,STOCK,WALL,MONO);
            for(int i=0;i<25;i++){limit.pause(WALL+i*2000L,MONO+i*2000L);limit.resume(WALL+i*2000L+1000,MONO+i*2000L+1000);}
            limit.end();
        }
        // 5. Automatic recordings: too short (discarded), relabels and the detection audit, the stock baseline, bad starts.
        {
            Run run=new Run(out,"automatic",true);
            run.startAutomatic(PROFILE,STOCK,ChargeSessionStore.LabelSource.GUESS,true,null,null,false,WALL,MONO);
            run.start(PROFILE,STOCK,WALL,MONO);
            charge(run,0,40,43,5000,2,p->2.5,p->null,false);
            run.stop(ChargeSessionStore.Stop.CHARGING_ENDED);
            run.startAutomatic(PROFILE,STOCK,ChargeSessionStore.LabelSource.GUESS,true,null,null,true,WALL+3600000,MONO+3600000);
            charge(run,3600000,40,47,5000,2,p->2.2,p->null,false);
            run.noteDetected(FAST);
            run.relabel(STOCK,ChargeSessionStore.LabelSource.DETECTED,false);
            run.relabel(FAST,ChargeSessionStore.LabelSource.DETECTED,true);
            run.noteDetected(STOCK);
            run.relabel(STOCK,ChargeSessionStore.LabelSource.CHOSEN,true);
            run.stop(ChargeSessionStore.Stop.CHARGING_ENDED);
            run.startAutomatic(PROFILE,FAST,ChargeSessionStore.LabelSource.SETTING,true,FAST,null,false,WALL+9000000,MONO+9000000);
            charge(run,9000000,60,62,10000,6,p->1.5,p->25d,false);
            run.stop(ChargeSessionStore.Stop.DISCONNECTED);
            run.startAutomatic(PROFILE,FAST,ChargeSessionStore.LabelSource.DETECTED,false,null,null,false,WALL+9900000,MONO+9900000);
            run.relabel(STOCK,ChargeSessionStore.LabelSource.DETECTED,true);
            run.stop(ChargeSessionStore.Stop.STOPPED);
            run.startAutomatic(PROFILE,FAST,ChargeSessionStore.LabelSource.DETECTED,true,STOCK,null,false,WALL+9950000,MONO+9950000);
            run.startAutomatic(PROFILE,FAST,ChargeSessionStore.LabelSource.DETECTED,true,STOCK,FAST,true,WALL+9950000,MONO+9950000);
            run.stop(ChargeSessionStore.Stop.STOPPED);
            run.start("bad profile!",STOCK,WALL,MONO);
            run.start(PROFILE,STOCK,0,MONO);
            run.start(PROFILE,STOCK,WALL,Long.MAX_VALUE);
            run.end();
        }
    }

    // ------------------------------------------------------------------------------------------------ journals read back

    private static Method method(Class<?> type,String name,Class<?>... args)throws Exception{Method m=type.getDeclaredMethod(name,args);m.setAccessible(true);return m;}
    private static Object field(Object owner,String name)throws Exception{Field f=owner.getClass().getDeclaredField(name);f.setAccessible(true);return f.get(owner);}
    private static Class<?> inner(String name){for(Class<?> c:ChargeSessionStore.class.getDeclaredClasses())if(c.getSimpleName().equals(name))return c;throw new AssertionError(name);}

    /** The journals read back: each a recording above ("run"), an edit of the first one ("base", "edits"), or a literal. */
    private static final List<String> TEXTS = new ArrayList<String>();
    private static final List<String[]> SOURCES = new ArrayList<String[]>();
    private static void literal(String text){TEXTS.add(text);SOURCES.add(new String[]{"text",text});}
    /** Edits of the first journal: "all" (String.replace), "first" (replaceFirst of a plain string), "chop", "append", "v1". */
    private static void edited(String... edits){
        String text=TEXTS.get(0);
        for(int i=0;i<edits.length;){
            String kind=edits[i++];
            if(kind.equals("all")){text=text.replace(edits[i],edits[i+1]);i+=2;}
            else if(kind.equals("first")){text=text.replaceFirst(java.util.regex.Pattern.quote(edits[i]),java.util.regex.Matcher.quoteReplacement(edits[i+1]));i+=2;}
            else if(kind.equals("chop"))text=text.substring(0,text.length()-1);
            else if(kind.equals("append")){text=text+edits[i++];}
            else if(kind.equals("v1")){
                String[] lines=text.split("\n",-1);StringBuilder v1=new StringBuilder(lines[0].replace("charge-v2","charge-v1")+"\n");
                for(int k=1;k<lines.length;k++){String[] p=lines[k].split(",",-1);if(p[0].equals("s"))v1.append(String.join(",",Arrays.copyOfRange(p,0,9))).append('\n');}
                text=v1.append("end,COMPLETE\n").toString();
            }else throw new AssertionError(kind);
        }
        TEXTS.add(text);String[] source=new String[edits.length+1];source[0]="edits";System.arraycopy(edits,0,source,1,edits.length);SOURCES.add(source);
    }

    private static void journals(ParityExport.Json out)throws Exception{
        TEXTS.clear();SOURCES.clear();
        for(int i=0;i<JOURNALS.size();i++){TEXTS.add(JOURNALS.get(i));SOURCES.add(new String[]{"run",JOURNAL_KEYS.get(i)});}
        String base=JOURNALS.get(0);
        String[] lines=base.split("\n",-1);
        // Hand-made variants: an old charge-v1 journal, damaged lines, and edge values.
        edited("v1");
        edited("all","\n","\r\n");
        edited("chop");
        edited("all","end,COMPLETE","end,INTERRUPTED");
        edited("all","end,COMPLETE\n","");
        edited("append","end,COMPLETE\n");
        edited("all",",STOCK,",",FAST,");
        edited("first",PROFILE,"bad profile");
        edited("first",PROFILE,OTHER);
        literal(lines[0]+"\n"+lines[1].replace(",0,charge-",",2,charge-")+"\n");
        literal(lines[0]+"\n"+lines[1].replaceFirst(",-",",-0")+"\nend,STOPPED\n");
        String s=lines[1];String[] p=s.split(",",-1);
        literal(lines[0]+"\n"+s.replace(","+p[6]+",",","+p[6]+"1,")+"\n");
        literal(lines[0]+"\n"+s.replace(p[9],"bad version!")+"\nend,STOPPED\n");
        p[10]="-1";literal(lines[0]+"\n"+String.join(",",p)+"\nend,STOPPED\n");
        p=s.split(",",-1);p[12]="100.5";literal(lines[0]+"\n"+String.join(",",p)+"\nend,STOPPED\n");
        p=s.split(",",-1);p[15]="21";literal(lines[0]+"\n"+String.join(",",p)+"\nend,STOPPED\n");
        p=s.split(",",-1);p[13]="NOPE";literal(lines[0]+"\n"+String.join(",",p)+"\nend,STOPPED\n");
        p=s.split(",",-1);p[10]="NaN";literal(lines[0]+"\n"+String.join(",",p)+"\nend,STOPPED\n");
        p=s.split(",",-1);p[7]="";literal(lines[0]+"\n"+String.join(",",p)+"\nend,STOPPED\n");
        p=s.split(",",-1);p[7]="-40.5";literal(lines[0]+"\n"+String.join(",",p)+"\nend,STOPPED\n");
        p=s.split(",",-1);p[8]="2";literal(lines[0]+"\n"+String.join(",",p)+"\n");
        p=s.split(",",-1);p[3]="1e1";p[4]="5.0E1";p[5]="-2.0d";p[6]=String.valueOf(50*-2.0);literal(lines[0]+"\n"+String.join(",",p)+"\nend,STOPPED\n");
        literal(lines[0]+"\np,"+WALL+","+MONO+",1\np,"+WALL+","+(MONO+5)+",0\np,"+WALL+","+(MONO+9)+",2\nend,STOPPED\n");
        literal(lines[0]+"\np,"+WALL+","+MONO+",0\n");
        literal(lines[0]+"\np,"+WALL+","+MONO+",1\np,"+WALL+","+(MONO+5)+",1\n");
        literal(lines[0]+"\np,"+WALL+","+MONO+",1\np,"+WALL+","+(MONO-5)+",0\n");
        literal(lines[0]+"\nend,STOPPED\np,"+WALL+","+MONO+",1\n");
        literal(lines[0]+"\n\nend,STOPPED\n");
        literal(lines[0].replace("charge-v2","charge-v3")+"\n");
        literal(lines[0].replace(","+WALL+",",",0,")+"\n");
        literal(lines[0].replace(","+WALL+",",","+Long.MAX_VALUE+",")+"\n");
        literal(lines[0]+"\n"+repeat("x",513)+"\n");
        literal("");
        Class<?> session=inner("Session"),facts=inner("Facts"),finishing=inner("FinishingCurve");
        Method parse=method(ChargeSessionStore.class,"parse",byte[].class),of=method(facts,"of",session),line=method(facts,"line"),
                evidence=method(session,"evidence"),usable=method(ChargeSessionStore.class,"usableSteps",session),
                gauge=method(ChargeSessionStore.class,"gaugeCharge",session),observed=method(session,"observedCompletion");
        for(int index=0;index<TEXTS.size();index++){
            String text=TEXTS.get(index);String[] source=SOURCES.get(index);
            out.open('{').key("source").open('[');for(String part:source)out.str(part);out.close(']');
            Object read=parse.invoke(null,(Object)text.getBytes(StandardCharsets.UTF_8));
            if(read==null){out.key("expect").str("unreadable").close('}');continue;}
            out.key("expect").str((String)line.invoke(of.invoke(null,read)));
            Long completion=(Long)observed.invoke(read);
            out.key("observed");if(completion==null)out.nul();else out.num(completion);
            double[] steps=(double[])usable.invoke(null,read);out.key("usable").open('[').dbl(steps[0]).dbl(steps[1]).close(']');
            double[] charge=(double[])gauge.invoke(null,read);out.key("gauge");
            if(charge==null)out.nul();else out.open('[').dbl(charge[0]).dbl(charge[1]).close(']');
            Object e=evidence.invoke(read);out.key("evidence");
            if(e==null)out.nul();
            else{
                out.open('{');
                bins(out,"minutes",(double[])field(e,"minutes"));bins(out,"watts",(double[])field(e,"watts"));
                boolean[] outside=(boolean[])field(e,"outsideTemperature");StringBuilder flags=new StringBuilder();for(boolean b:outside)flags.append(b?'1':'0');
                out.key("outside").str(flags.toString());
                int[] jump=(int[])field(e,"jump");out.key("jump");if(jump==null)out.nul();else out.open('[').num(jump[0]).num(jump[1]).close(']');
                Object f=field(e,"finishing");out.key("finishing");
                if(f==null)out.nul();
                else{
                    @SuppressWarnings("unchecked") List<Object> points=(List<Object>)field(f,"points");
                    Object first=points.get(0);
                    out.open('{').key("count").num(points.size()).key("startMono").num((Long)field(first,"mono")).close('}');
                }
                out.close('}');
            }
            out.close('}');
        }
    }
    private static void bins(ParityExport.Json out,String key,double[] values){out.key(key).open('[');for(double v:values)out.dbl(v);out.close(']');}

    // ------------------------------------------------------------------------------------------------ libraries

    /** A folder of saved journals with fixed names and times, and what the store makes of it. */
    private static void libraries(ParityExport.Json out)throws Exception{
        // Fixed ids: manual, and automatic with each label mark (CHOSEN, DETECTED, GUESS, the baseline, SETTING).
        String[] marks={"4","4","4","4","4","a01","b12","c00","c03","d10","a20","b21"};
        List<String[]> files=new ArrayList<String[]>();
        int other=-1;for(int i=0;i<SOURCES.size();i++)if(SOURCES.get(i).length==4&&SOURCES.get(i)[3].equals(OTHER))other=i;
        for(int i=0;i<JOURNALS.size();i++){
            String mark=marks[i%marks.length];
            String id=String.format("%08x-0000-%s000-%s%s00-000000000000",i+1,mark.substring(0,1),mark.length()>1?mark.substring(1,2):"8",mark.length()>2?mark.substring(2,3):"0");
            files.add(new String[]{id+".csv",String.valueOf(i),String.valueOf(WALL+i*86_400_000L)});
        }
        // A copy on another scooter, an unreadable file and a leftover.
        files.add(new String[]{"0000ff01-0000-4000-8000-000000000000.csv",String.valueOf(other),String.valueOf(WALL-5000)});
        files.add(new String[]{"0000ff02-0000-4000-8000-000000000000.csv","=not a journal\n",String.valueOf(WALL-4000)});
        files.add(new String[]{"0000ff03-0000-4000-8000-000000000000.csv.repair","=partial",String.valueOf(WALL-3000)});
        library(out,"all",files,ChargeSessionStore.MAX_RECORDINGS,ChargeSessionStore.BUDGET_BYTES,false);
        library(out,"count 6",files,6,ChargeSessionStore.BUDGET_BYTES,true);
        library(out,"budget",files,ChargeSessionStore.MAX_RECORDINGS,25_000,true);
        // Recovery: journals a process death left running (the first journal cut before its end line, as literals).
        List<String[]> running=new ArrayList<String[]>();
        String text=JOURNALS.get(0);String open=text.substring(0,text.indexOf("end,"));
        running.add(new String[]{"00000001-0000-4000-8000-000000000000.active","="+open,String.valueOf(WALL)});
        running.add(new String[]{"00000002-0000-c000-8000-000000000000.active","="+open.substring(0,open.indexOf("\ns,",2000)+1),String.valueOf(WALL+1)});
        running.add(new String[]{"00000003-0000-a000-0000-000000000000.active","="+open,String.valueOf(WALL+2)});
        running.add(new String[]{"00000004-0000-4000-8000-000000000000.active","="+open+"end,STOPPED\n",String.valueOf(WALL+3)});
        running.add(new String[]{"00000005-0000-4000-8000-000000000000.active.mapping","=x",String.valueOf(WALL+4)});
        running.add(new String[]{"00000006-0000-4000-8000-000000000000.csv","1",String.valueOf(WALL+5)});
        library(out,"recovery",running,2,ChargeSessionStore.BUDGET_BYTES,false);
    }
    /** A library file's text: "=literal" or a journal's index. */
    private static String content(String spec){return spec.startsWith("=")?spec.substring(1):TEXTS.get(Integer.parseInt(spec));}

    private static void library(ParityExport.Json out,String name,List<String[]> files,int max,long budget,boolean maintain)throws Exception{
        File dir=Files.createTempDirectory("charge-library").toFile();
        out.open('{').key("name").str(name).key("max").num(max).key("budget").num(budget).key("maintain").bool(maintain).key("files").open('[');
        for(String[] file:files){
            File target=new File(dir,file[0]);Files.write(target.toPath(),content(file[1]).getBytes(StandardCharsets.UTF_8));target.setLastModified(Long.parseLong(file[2]));
            out.open('{').key("name").str(file[0]).key("modified").num(Long.parseLong(file[2]));
            if(file[1].startsWith("="))out.key("text").str(file[1].substring(1));else out.key("journal").num(Integer.parseInt(file[1]));
            out.close('}');
        }
        out.close(']');
        java.lang.reflect.Constructor<ChargeSessionStore> make=ChargeSessionStore.class.getDeclaredConstructor(File.class,ChargeSessionStore.AutomaticRules.class,int.class,long.class);
        make.setAccessible(true);
        ChargeSessionStore store=make.newInstance(dir,ChargeAutoRecordPolicy.RULES,max,budget);
        out.key("afterOpen").str(listing(dir)).key("expect").str("ok");
        // Recovery renames (and appends to) journals now: give every file its listed time back, so the order is the cases'.
        for(String[] file:files){
            File saved=new File(dir,file[0].replace(".active",".csv"));
            if(saved.exists())saved.setLastModified(Long.parseLong(file[2]));
        }
        if(maintain){
            out.key("removed").num(store.maintain()).key("afterMaintain").str(listing(dir));
            out.key("facts").open('[');
            String[] names=dir.list();Arrays.sort(names);
            for(String item:names){
                File file=new File(dir,item);
                out.open('{').key("name").str(item).key("compressed").bool(ChargeSessionStore.compressed(file)).key("expect").str(String.valueOf(ChargeSessionStore.gzipComment(file)));
                out.key("plainLength").num(readPlain(file).length).key("gzipSha256").str(sha256(Files.readAllBytes(file.toPath()))).close('}');
            }
            out.close(']');
            // One compressed file as Java wrote it, for Swift to read.
            for(String item:names)if(ChargeSessionStore.compressed(new File(dir,item))){
                out.key("gzipName").str(item).key("gzip").str(Base64.getEncoder().encodeToString(Files.readAllBytes(new File(dir,item).toPath())));break;
            }
        }
        snapshot(out,store.snapshot(),!maintain);
        out.key("history").open('[');
        for(String profile:new String[]{PROFILE,OTHER,"bad profile"}){
            for(ChargeSessionStore.HistorySession h:store.history(profile,2)){
                out.open('{').key("profile").str(profile).key("id").str(h.id).key("charger").str(h.charger.name()).key("stop").str(String.valueOf(h.stop))
                        .key("startedWall").num(h.startedWall).key("startedMono").num(h.startedMono).key("points").num(h.points.size())
                        .key("observedCompleteWall").str(String.valueOf(h.observedCompleteWall)).key("pausedMs").num(h.pausedMs).key("pauses").num(h.pauses)
                        .key("chargerPausedMs").num(h.chargerPausedMs).key("chargerPauses").num(h.chargerPauses).key("labelSource").str(String.valueOf(h.labelSource))
                        .key("first").dbl(h.firstPercent).key("last").dbl(h.lastPercent).key("lastSampleMono").num(h.lastSampleMono).key("light").bool(h.light)
                        .key("expect").str(h.points.isEmpty()?"":h.points.get(h.points.size()-1).batteryPercent+"/"+h.points.get(0).power).close('}');
            }
        }
        out.close(']');
        StringWriter export=new StringWriter();int count=store.exportJson(PROFILE,export);
        String json=export.toString();
        java.security.MessageDigest sha=java.security.MessageDigest.getInstance("SHA-256");StringBuilder hex=new StringBuilder();
        for(byte b:sha.digest(json.getBytes(StandardCharsets.UTF_8)))hex.append(String.format("%02x",b));
        out.key("exportCount").num(count).key("exportLength").num(json.length()).key("exportSha256").str(hex.toString()).key("exportStart").str(json.substring(0,Math.min(1500,json.length())));
        out.close('}');
        for(File file:dir.listFiles())file.delete();dir.delete();
    }
    private static byte[] readPlain(File file)throws IOException{
        try(java.io.InputStream in=ChargeSessionStore.open(file)){java.io.ByteArrayOutputStream all=new java.io.ByteArrayOutputStream();byte[] b=new byte[65536];for(int n;(n=in.read(b))!=-1;)all.write(b,0,n);return all.toByteArray();}catch(java.util.zip.ZipException|java.io.EOFException e){return new byte[0];}
    }
    /**
     * ParityExport's check for this file: byte for byte, except the compressed files' bytes ("gzipSha256", "gzip"), which
     * come from the JDK's zlib build (the Mac's matches Darwin's, which the Swift tests compare against; a Linux JDK may
     * deflate differently). Everything else, the facts and the plain journals inside included, must match exactly.
     */
    static boolean matches(byte[] committed,byte[] wanted){
        return strip(new String(committed,StandardCharsets.UTF_8)).equals(strip(new String(wanted,StandardCharsets.UTF_8)));
    }
    private static String strip(String json){return json.replaceAll("\"gzipSha256\":\"[0-9a-f]{64}\"","\"gzipSha256\":\"\"").replaceAll("\"gzip\":\"[A-Za-z0-9+/=]*\"","\"gzip\":\"\"");}
    private static String sha256(byte[] bytes)throws Exception{
        java.security.MessageDigest sha=java.security.MessageDigest.getInstance("SHA-256");StringBuilder hex=new StringBuilder();
        for(byte b:sha.digest(bytes))hex.append(String.format("%02x",b));return hex.toString();
    }
    private static String repeat(String s,int n){StringBuilder b=new StringBuilder();for(int i=0;i<n;i++)b.append(s);return b.toString();}
    private static String listing(File dir){String[] names=dir.list();Arrays.sort(names);return String.join(" ",names);}

    /** bytes: only for plain folders (compressed sizes depend on the JDK's zlib build). */
    private static void snapshot(ParityExport.Json out,ChargeSessionStore.Snapshot snapshot,boolean bytes){
        out.key("snapshot").open('{').key("sessions").num(snapshot.sessions);
        if(bytes)out.key("bytes").num(snapshot.bytes);
        out.key("qualified").open('[');
        for(String profile:new String[]{PROFILE,OTHER})for(ChargeSessionStore.Charger c:ChargeSessionStore.Charger.values())out.num(snapshot.qualifiedRecordings(profile,c));
        out.close(']');
        out.key("gauge").open('[');
        for(Map.Entry<String,BatteryCapacityEstimate.ChargeEvidence> e:new java.util.TreeMap<String,BatteryCapacityEstimate.ChargeEvidence>(snapshot.gaugeCharge).entrySet())
            out.open('{').key("profile").str(e.getKey()).key("ah").dbl(e.getValue().ah).key("points").dbl(e.getValue().points).key("sessions").num(e.getValue().sessions).close('}');
        out.close(']');
        out.key("usable").open('[');
        for(Map.Entry<String,UsableCapacity.Learned> e:new java.util.TreeMap<String,UsableCapacity.Learned>(snapshot.usableCapacity).entrySet())
            out.open('{').key("profile").str(e.getKey()).key("ah").dbl(e.getValue().ahPer100).key("recordings").num(e.getValue().recordings).key("provisional").bool(e.getValue().provisional).close('}');
        out.close(']');
        out.key("curves").open('[');
        for(Map.Entry<String,ChargeSessionStore.Curve> e:new java.util.TreeMap<String,ChargeSessionStore.Curve>(snapshot.curves).entrySet()){
            ChargeSessionStore.Curve curve=e.getValue();ChargeSessionStore.Summary summary=curve.summary();
            out.open('{').key("key").str(e.getKey()).key("qualified").num(curve.qualifiedSessions).key("jump").str(summary.jumpFrom+"-"+summary.jumpTo+"x"+summary.jumpRecordings);
            out.key("finishStarts").open('[');for(double start:summary.finishStarts)out.dbl(start);out.close(']');
            StringBuilder coverage=new StringBuilder();
            out.key("bins").open('[');
            for(ChargeSessionStore.Summary.Bin bin:summary.bins){
                coverage.append(bin.coverage.name().charAt(0));
                out.open('[').num(bin.sessions);if(bin.minutes==null)out.nul();else out.dbl(bin.minutes);if(bin.watts==null)out.nul();else out.dbl(bin.watts);
                out.bool(bin.finishCovered).bool(bin.outsideTemperature).close(']');
            }
            out.close(']').key("expect").str(coverage.toString());
            out.key("queries").open('[');
            for(double soc:new double[]{20,25.5,37,40,50,62.25,80,84,90,95,99})for(double target:new double[]{80,95,100}){
                out.open('[').dbl(soc).dbl(target);duration(out,curve.estimate(soc,target));duration(out,curve.estimateProvisional(soc,target));
                duration(out,curve.estimateJoined(soc,target,false));duration(out,curve.estimateJoined(soc,target,true));
                out.close(']');
            }
            for(double soc:new double[]{40,60,85,90,96,99})for(double watts:new double[]{20,100,300,400}){
                out.open('[').dbl(soc).dbl(watts);duration(out,curve.estimateFinishing(soc,watts));duration(out,curve.estimateFinishing(soc,watts,52.5));
                Double family=curve.familyWatts(soc);if(family==null)out.nul();else out.dbl(family);
                out.str(curve.powerMatch(soc,watts).name()).str(curve.powerMatch(soc,watts,true).name()).str(curve.familyPowerMatch(soc,watts).name()).close(']');
            }
            out.close(']').close('}');
        }
        out.close(']').close('}');
    }
    private static void duration(ParityExport.Json out,ChargeSessionStore.Duration d){
        if(d==null){out.nul();return;}
        out.open('[').dbl(d.minutes).num(d.sessions).bool(d.provisional).bool(d.single).dbl(d.joinedAt).close(']');
    }


    // ------------------------------------------------------------------------------------------------ recording rules

    static ChargeSessionStore.Frame tick(long mono,double state,double soc,double volts,double amps,long age){
        long at=mono-age;
        return new ChargeSessionStore.Frame(WALL+mono,mono,value(state,at),value(soc,at),value(volts,at),value(amps,at),null);
    }
    private static void frameJson(ParityExport.Json out,ChargeSessionStore.Frame f){
        out.key("frame");if(f==null){out.nul();return;}
        out.open('{').key("wall").num(f.wall).key("mono").num(f.mono);
        String[] keys={"state","soc","voltage","current"};ChargeSessionStore.Value[] values={f.state,f.soc,f.voltage,f.current};
        for(int i=0;i<4;i++){out.key(keys[i]).open('{').key("mono").num(values[i].mono).key("source").num(values[i].source).key("value").dbl(values[i].value).close('}');}
        out.key("temperature").nul().close('}');
    }
    private static void rules(ParityExport.Json out)throws Exception{
        // ChargeRecoveryPolicy: one policy per run, each evaluate with its facts and result.
        long start=MONO;
        Object[][][] runs={
            {{start+1000,"p","s",0L,true,true,true,true,true,"s",tick(start+1000,1,50,50,-2,0)}},
            {{start+1000,"p","s",1L,true,true,true,true,true,"s",null},{start+2000,"q","s",0L,true,true,true,true,true,"s",null}},
            {{start+1000,"p","t",0L,true,true,true,true,true,"s",null},{start+1000,"p","s",0L,false,true,true,true,true,"s",null},
             {start+1000,"p","s",0L,true,false,true,true,true,"s",null},{start-1,"p","s",0L,true,true,true,true,true,"s",null},
             {start+ChargeSessionStore.MAX_SESSION_MS,"p","s",0L,true,true,true,true,true,"s",null}},
            {{start+1000,"p","s",0L,true,true,false,false,false,null,null}},
            {{start+1000,"p","s",0L,true,true,true,true,true,"other",tick(start+1000,1,50,50,-2,0)}},
            // A loss, waiting, a reconnect with stale readings, then fresh charging readings: resumed.
            {{start+1000,"p","s",0L,true,true,false,false,true,null,null},{start+2000,"p","s",0L,true,true,false,false,true,null,null},
             {start+3000,"p","s",0L,true,true,true,false,true,"s",tick(start+3000,1,50,50,-2,0)},
             {start+4000,"p","s",0L,true,true,true,true,true,"s",tick(start+4000,1,50,50,-2,3500)},
             {start+5000,"p","s",0L,true,true,true,true,true,"s",tick(start+5000,1,50,50,-2,0)},
             {start+6000,"p","s",0L,true,true,true,true,true,"s",tick(start+6000,1,50,50,-2,0)}},
            // A loss, then charging off below 99%: resumed into a pause; another loss, then state 2: ended.
            {{start+1000,"p","s",0L,true,true,false,false,true,null,null},{start+9000,"p","s",0L,true,true,true,true,true,"s",tick(start+9000,0,50,50,0,0)},
             {start+10000,"p","s",0L,true,true,false,false,true,null,null},{start+19000,"p","s",0L,true,true,true,true,true,"s",tick(start+19000,2,50,50,0,0)}},
            // A loss at 99%, then charging ended with a paired reading: resumed; a loss that outlasts the timeout.
            {{start+1000,"p","s",0L,true,true,false,false,true,null,null},{start+9000,"p","s",0L,true,true,true,true,true,"s",tick(start+9000,0,99,50,-0.5,0)},
             {start+10000,"p","s",0L,true,true,false,false,true,null,null},{start+10000+ChargeRecoveryPolicy.RECOVERY_TIMEOUT_MS,"p","s",0L,true,true,false,false,true,null,null}},
            {{start+1000,"p","s",0L,true,true,false,false,true,null,null},{start+500,"p","s",0L,true,true,false,false,true,null,null}},
        };
        for(Object[][] run:runs){
            ChargeRecoveryPolicy policy=new ChargeRecoveryPolicy("p","s",start,0);
            out.open('{').key("kind").str("recovery").key("steps").open('[');
            StringBuilder results=new StringBuilder();
            for(Object[] e:run){
                ChargeSessionStore.Frame f=(ChargeSessionStore.Frame)e[10];
                out.open('{').key("now").num((Long)e[0]).key("profile").str((String)e[1]).key("serial").str((String)e[2]).key("sequence").num((Long)e[3])
                        .key("permissions").bool((Boolean)e[4]).key("bluetooth").bool((Boolean)e[5]).key("connected").bool((Boolean)e[6]).key("ready").bool((Boolean)e[7])
                        .key("recoverable").bool((Boolean)e[8]).key("transport");
                if(e[9]==null)out.nul();else out.str((String)e[9]);
                frameJson(out,f);out.close('}');
                ChargeRecoveryPolicy.Result r=policy.evaluate((Long)e[0],(String)e[1],(String)e[2],(Long)e[3],(Boolean)e[4],(Boolean)e[5],(Boolean)e[6],(Boolean)e[7],(Boolean)e[8],(String)e[9],f);
                results.append(r.stop).append('/').append(r.record).append('/').append(r.beganRecovery).append('/').append(r.resumed).append('/').append(policy.recovering()).append('/').append(policy.remainingMs((Long)e[0]+1000)).append(' ');
            }
            out.close(']').key("expect").str(results.toString()).close('}');
        }
        for(String[] bad:new String[][]{{null,"s"},{"","s"},{"p",null},{"p",""}}){
            String r;try{new ChargeRecoveryPolicy(bad[0],bad[1],start,0);r="ok";}catch(IllegalArgumentException e){r="throws";}
            out.open('{').key("kind").str("recoveryBad").key("profile").str(String.valueOf(bad[0])).key("profileNull").bool(bad[0]==null)
                    .key("serial").str(String.valueOf(bad[1])).key("serialNull").bool(bad[1]==null).key("expect").str(r).close('}');
        }
        // ChargeInvite.
        Object[] stored={null,"dismissed","sent","later",Boolean.TRUE,"SENT"};
        for(boolean chosen:new boolean[]{false,true})for(int i=0;i<stored.length;i++)
            out.open('{').key("kind").str("invite").key("chosen").bool(chosen).key("stored").num(i).key("expect").str(String.valueOf(ChargeInvite.shows(chosen,stored[i]))).close('}');
        String[][] handOvers={{"opened","paused","stopped+"},{"opened","paused","resumed","stopped+"},{"opened","stopped-"},{"opened","stoppedc"},{"stopped+"},{"opened","paused","stopped+","stopped+"}};
        for(String[] steps:handOvers){
            ChargeInvite.HandOver h=new ChargeInvite.HandOver();StringBuilder r=new StringBuilder();
            for(String step:steps){
                if(step.equals("opened"))h.opened();else if(step.equals("paused"))h.paused();else if(step.equals("resumed"))h.resumed();
                else r.append(h.stopped(!step.equals("stopped-"),step.equals("stoppedc")));
                r.append(h.pending()).append(' ');
            }
            out.open('{').key("kind").str("handOver").key("steps").str(String.join(" ",steps)).key("expect").str(r.toString()).close('}');
        }
        // ChargeEstimateTip.
        List<Map<String,Object>> maps=new ArrayList<Map<String,Object>>();
        maps.add(null);maps.add(new java.util.HashMap<String,Object>());
        Map<String,Object> m=new java.util.HashMap<String,Object>();m.put("estimate_tip_hidden_no_recordings",Boolean.TRUE);maps.add(m);
        m=new java.util.HashMap<String,Object>();m.put("estimate_tip_hidden_other_charger",Boolean.TRUE);m.put("estimate_tip_hidden_no_recordings","true");maps.add(m);
        for(int mi=0;mi<maps.size();mi++)for(boolean shown:new boolean[]{false,true})for(Boolean saved:new Boolean[]{null,false,true})
            for(boolean recording:new boolean[]{false,true})for(boolean other:new boolean[]{false,true}){
                ChargeEstimateTip.Tip tip=ChargeEstimateTip.choose(shown,saved,recording,other,maps.get(mi));
                out.open('{').key("kind").str("tip").key("map").num(mi).key("shown").bool(shown).key("saved").str(String.valueOf(saved)).key("recording").bool(recording).key("other").bool(other)
                        .key("expect").str(tip+"/"+ChargeEstimateTip.withCharger(ChargeEstimateTip.choose(shown,saved,recording,maps.get(mi)),shown,other,maps.get(mi))
                                +"/"+ChargeEstimateTip.withKeepOn(tip,shown,recording)+"/"+(tip==null?"":ChargeEstimateTip.icon(tip)+":"+tip.hiddenKey())).close('}');
            }
        for(int n:new int[]{0,1})for(boolean evidence:new boolean[]{false,true})
            out.open('{').key("kind").str("saved").key("sessions").num(n).key("evidence").bool(evidence).key("expect").str(String.valueOf(ChargeEstimateTip.savedFromSnapshot(n,evidence))).close('}');
        // RecordChargerHint: pure helpers, then observation runs against curves learned from the journals above.
        for(double saved:new double[]{0,90,100,300})for(double live:new double[]{0.5,40,60,95,170,190,600})
            out.open('{').key("kind").str("farOff").key("saved").dbl(saved).key("live").dbl(live).key("expect").str(String.valueOf(RecordChargerHint.farOff(saved,live))).close('}');
        ChargeSessionStore.Charger[] chargers={null,ChargeSessionStore.Charger.STOCK,ChargeSessionStore.Charger.HIGH_SPEED};
        ChargeSessionStore.LabelSource[] sources={null,ChargeSessionStore.LabelSource.GUESS,ChargeSessionStore.LabelSource.CHOSEN};
        for(ChargeSessionStore.Charger c:chargers)for(int way:new int[]{-1,0,1})for(ChargeSessionStore.LabelSource src:sources)for(boolean recording:new boolean[]{false,true})
            for(boolean slowed:new boolean[]{false,true})
                out.open('{').key("kind").str("hintShow").key("charger").str(String.valueOf(c)).key("way").num(way).key("source").str(String.valueOf(src)).key("recording").bool(recording).key("slowed").bool(slowed)
                        .key("expect").str(RecordChargerHint.otherFamily(c,way)+"/"+RecordChargerHint.show(true,true,recording,src,c,slowed,true)+"/"+RecordChargerHint.show(true,way!=0,recording,slowed,true)
                                +"/"+RecordChargerHint.fileable(src,c)).close('}');
        File dir=Files.createTempDirectory("charge-hint").toFile();
        int[] journals={0,1,2,3,4};
        for(int i:journals){File f=new File(dir,String.format("%08x-0000-4000-8000-000000000000.csv",i+1));Files.write(f.toPath(),TEXTS.get(i).getBytes(StandardCharsets.UTF_8));f.setLastModified(WALL+i);}
        ChargeSessionStore.Snapshot snapshot=new ChargeSessionStore(dir).snapshot();
        for(File f:dir.listFiles())f.delete();dir.delete();
        ChargeSessionStore.Curve stock=snapshot.curves.get(ChargeSessionStore.key(PROFILE,ChargeSessionStore.Charger.STOCK)),fast=snapshot.curves.get(ChargeSessionStore.key(PROFILE,ChargeSessionStore.Charger.HIGH_SPEED));
        String[] curveSets={"stock","fast","both"};
        for(String set:curveSets)for(int variant=0;variant<5;variant++){
            RecordChargerHint hint=new RecordChargerHint();StringBuilder r=new StringBuilder();
            out.open('{').key("kind").str("hint").key("journals").str("0 1 2 3 4").key("curves").str(set).key("variant").num(variant).key("steps").open('[');
            ChargeSessionStore.Curve s1=set.equals("fast")?null:stock,f1=set.equals("stock")?null:fast;
            double amps=set.equals("fast")?-1.6:-6.5;
            for(int k=0;k<40;k++){
                long frameMs=MONO+k*5000L,now=frameMs+200;
                String profile=variant==1&&k==20?OTHER:PROFILE;boolean charging=!(variant==2&&k==25);
                double soc=64+k*0.05;if(variant==3&&k==30)soc=59;
                if(variant==4&&k==18){hint.disconnected();r.append("d ");}
                if(variant==4&&k==33)frameMs+=20000;
                out.open('[').str(profile).bool(charging).dbl(soc).dbl(51.2).dbl(amps).num(frameMs).num(now).close(']');
                hint.observe(profile,charging,soc,51.2,amps,frameMs,now,s1,f1);
                r.append(hint.sustained(PROFILE,now)).append(':').append(hint.otherFamily(PROFILE,now)).append(' ');
            }
            out.close(']').key("expect").str(r.toString()).close('}');
        }
        out.open('{').key("kind").str("hintReset");
        RecordChargerHint hint=new RecordChargerHint();
        hint.observe(PROFILE,true,60d,51.2,-6.5,MONO,MONO,stock,null);hint.observe(null,true,60d,51.2,-6.5,MONO+5000,MONO+5000,stock,null);
        hint.observe(PROFILE,true,null,51.2,-6.5,MONO+10000,MONO+10000,stock,null);hint.observe(PROFILE,true,60d,51.2,null,MONO+15000,MONO+15000,stock,null);
        out.key("expect").str(hint.sustained(PROFILE,MONO+15000)+"/"+hint.otherFamily(PROFILE,MONO+15000)).close('}');
    }

    // ------------------------------------------------------------------------------------------------ policy

    private static void policy(ParityExport.Json out){
        ChargeSessionStore.Charger[] chargers={null,ChargeSessionStore.Charger.STOCK,ChargeSessionStore.Charger.HIGH_SPEED};
        for(ChargeSessionStore.Charger setting:chargers)for(ChargeSessionStore.Charger detected:chargers)
            for(int[] counts:new int[][]{{0,0},{1,0},{0,1},{2,2},{1,3}})for(boolean baseline:new boolean[]{false,true}){
                ChargeAutoRecordPolicy.Label label=ChargeAutoRecordPolicy.label(setting,detected,counts[0],counts[1],baseline);
                out.open('{').key("kind").str("label").key("setting").str(String.valueOf(setting)).key("detected").str(String.valueOf(detected))
                        .key("stock").num(counts[0]).key("fast").num(counts[1]).key("baseline").bool(baseline)
                        .key("expect").str(label.charger+"/"+label.source+"/"+label.setting+"/"+ChargeAutoRecordPolicy.baseline(label)).close('}');
                out.open('{').key("kind").str("detectedLabel").key("setting").str(String.valueOf(setting)).key("detected").str(String.valueOf(detected))
                        .key("learned").str(String.valueOf(chargers[counts[0]%3])).key("expect").str(String.valueOf(ChargeAutoRecordPolicy.detectedLabel(setting,detected,chargers[counts[0]%3]))).close('}');
            }
        for(ChargeSessionStore.LabelSource source:new ChargeSessionStore.LabelSource[]{null,ChargeSessionStore.LabelSource.CHOSEN,ChargeSessionStore.LabelSource.DETECTED,ChargeSessionStore.LabelSource.GUESS,ChargeSessionStore.LabelSource.SETTING})
            for(ChargeSessionStore.Charger current:chargers)for(ChargeSessionStore.Charger detected:chargers){
                out.open('{').key("kind").str("relabel").key("source").str(String.valueOf(source)).key("current").str(String.valueOf(current)).key("detected").str(String.valueOf(detected))
                        .key("expect").str(String.valueOf(ChargeAutoRecordPolicy.relabel(source,current,detected))+"/"+ChargeAutoRecordPolicy.countsAsCharger(source)
                                +"/"+ChargeAutoRecordPolicy.choiceAllowed(current!=null,source)).close('}');
            }
        for(long ran:new long[]{0,599_999,600_000,3_600_000})for(double gained:new double[]{0,4.9,5,30})
            out.open('{').key("kind").str("keep").key("ran").num(ran).key("gained").dbl(gained).key("expect").str(String.valueOf(ChargeAutoRecordPolicy.keep(ran,gained))).close('}');
        for(int speed:new int[]{0,48,49,300})for(long age:new long[]{-1,0,3000,3001})for(boolean connected:new boolean[]{false,true})
            out.open('{').key("kind").str("movedAway").key("speed").num(speed).key("age").num(age).key("connected").bool(connected)
                    .key("expect").str(String.valueOf(ChargeAutoRecordPolicy.movedAway(connected,speed,age<0?0:10_000,10_000+Math.max(0,age)))).close('}');
        for(boolean automatic:new boolean[]{false,true})for(boolean holds:new boolean[]{false,true})for(long off:new long[]{0,119_999,120_000,1_800_000})
            out.open('{').key("kind").str("chargeOffEnds").key("automatic").bool(automatic).key("holds").bool(holds).key("off").num(off)
                    .key("expect").str(ChargeAutoRecordPolicy.chargeOffEnds(automatic,holds,off)+"/"+ChargeAutoRecordPolicy.chargerOffWaitMs(automatic)
                            +"/"+ChargeAutoRecordPolicy.holdsAfterHandStop(holds,automatic)).close('}');
        for(String stored:new String[]{"","  a  b a ","bad! ok_1 "+repeat("x",129)+" y-2",null})
            out.open('{').key("kind").str("holds").key("stored").str(String.valueOf(stored)).key("isNull").bool(stored==null)
                    .key("expect").str(ChargeAutoRecordPolicy.store(ChargeAutoRecordPolicy.holds(stored))).close('}');
        for(double state:new double[]{0,1,2})for(long age:new long[]{0,5000,5001})
            out.open('{').key("kind").str("liveCharging").key("state").dbl(state).key("age").num(age)
                    .key("expect").str(String.valueOf(ChargeAutoRecordPolicy.liveCharging(value(state,MONO),MONO+age))+"/"+ChargeAutoRecordPolicy.clearsHold(age<=5000,state,false)).close('}');
    }
}
