using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Threading;
namespace Port495 {
public static class Bench {
 static long Now(){return Stopwatch.GetTimestamp();}
 static double Ms(long x){return x*1000.0/Stopwatch.Frequency;}
 static void Bin(string name,float[] a){using(var f=File.Create(name)){var d=new byte[1048576];for(int i=0;i<a.Length;){int n=Math.Min(d.Length/4,a.Length-i);Buffer.BlockCopy(a,i*4,d,0,n*4);f.Write(d,0,n*4);i+=n;}}}
 static double Rel(float[] value, BinaryReader r){double err=0,den=0;for(int i=0;i<value.Length;i++){double refVal=r.ReadSingle(),delta=value[i]-refVal;err+=delta*delta;den+=refVal*refVal;}return Math.Sqrt(err/den);}
 const int P=601*601;
 static void Slice(AmdOpenCL gpu,int b,int slot){for(int t=0;t<10;t+=3)for(int p=0;p<P;p+=65536)gpu.BPTile(p,Math.Min(65536,P-p),t,Math.Min(3,10-t),b,slot);}
 public static int Main(string[] args){CultureInfo.CurrentCulture=CultureInfo.InvariantCulture;
 try{return Run(args);}catch(Exception e){Console.Error.WriteLine(e);return 2;}}
 static int Run(string[] args){
 string dir=Path.GetFullPath(args[0]),mode=args[1],dest=Path.GetFullPath(args[2]);int n=1;
 if(!new[]{"gate","front","bp","front_replay","bp_replay"}.Contains(mode))throw new ArgumentException("mode");
 Directory.CreateDirectory(dest);string log=Path.Combine(dest,"status.txt");
 if(File.Exists(log))throw new IOException("existing run");File.WriteAllText(log,"START "+DateTimeOffset.Now+" "+mode+"\n");
 Scene scene=new Scene(Path.Combine(dir,"scene.bin"));bool bp=mode.StartsWith("bp"),paced=!mode.Contains("replay");
 using(var gpu=new AmdOpenCL(dir,scene.Constants,scene.Centers,scene.Ramp,scene.X,scene.Y))
 using(var src=new Playback(Path.Combine(dir,"true10_shared_adc.bin"),n)){
 Console.WriteLine("DEVICE "+gpu.Device+" MODE "+mode);int[] starts=new int[100];double[] speed=new double[100];
 if(mode=="gate"){
 double[] max=new double[20];using(var g=new BinaryReader(File.OpenRead(Path.Combine(dir,"geometry_reference.bin")))){
 for(int b=0;b<120;b++){var mat=scene.Model(b);for(int i=0;i<2000;i++)max[i%20]=Math.Max(max[i%20],Math.Abs(mat[i]-g.ReadDouble()));}}
 File.WriteAllLines(Path.Combine(dest,"geometry_max_abs.csv"),new[]{"row,max_abs"}.Concat(max.Select((v,i)=>(i+1)+","+v.ToString("R"))));
 if(max[8]>1e-10||max[9]>1e-6||max[16]>1e-6||max[17]>1e-5)throw new Exception("geometry mismatch");
 using(var hf=new BinaryReader(File.OpenRead(Path.Combine(dir,"hrrp_reference.bin"))))
 using(var errors=new StreamWriter(Path.Combine(dest,"hrrp_error.csv"))){
 errors.WriteLine("batch,target,complex_rel_error");foreach(int b in new[]{0,59,119}){scene.FrontParams(b,starts,speed);gpu.Front(src.Template[b],starts,speed,b,0);
 for(int t=0;t<10;t++){double e=Rel(gpu.ReadH(0,t,b),hf);errors.WriteLine((b+1)+","+(t+1)+","+e.ToString("R"));if(!(e<1e-4))throw new Exception("HRRP mismatch "+e);}}}
 var im=new float[2*P*10];for(int b=0;b<120;b++){scene.FrontParams(b,starts,speed);gpu.Front(src.Template[b],starts,speed,b,0);gpu.BeginBP(scene.Model(b),b,0);Slice(gpu,b,0);gpu.Finish();if(b%20==19)Console.WriteLine("gate "+(b+1)+"/120");}
 gpu.ReadImage(0,im);Bin(Path.Combine(dest,"image.bin"),im);
 using(var rr=new BinaryReader(File.OpenRead(Path.Combine(dir,"image_reference.bin"))))
 using(var err=new StreamWriter(Path.Combine(dest,"image_error.csv"))){
 err.WriteLine("target,complex_rel_error");var lane=new float[2*P];for(int t=0;t<10;t++){Array.Copy(im,lane.Length*t,lane,0,lane.Length);double e=Rel(lane,rr);err.WriteLine((t+1)+","+e.ToString("R"));if(!(e<1e-4))throw new Exception("image mismatch target "+(t+1)+": "+e);}}
 File.AppendAllText(log,"GATE_PASS\n");Console.WriteLine("GATE_PASS");return 0;}
 scene.FrontParams(0,starts,speed);gpu.Front(src.Template[0],starts,speed,0,0);
 if(bp){gpu.BeginBP(scene.Model(0),0,0);Slice(gpu,0,0);gpu.Finish();}
 var cpu=new float[n][];if(bp)for(int c=0;c<n;c++)cpu[c]=new float[2*P*10];
 var frontEnd=new long[n];var ready=new long[n];var feTicks=new long[n];var bpTicks=new long[n];var fit=new long[n];var download=new long[n];
 byte[] raw=new byte[40000000];int front=0,back=0,pixel=0,target=0;bool inBlock=false;long start=Now();string failure="";
 var batches=new long[n*120,3];if(paced)src.Start();
 while(front<120*n||(bp&&back<120*n)){
 if(src.Failure!=null)throw src.Failure;if(paced&&Volatile.Read(ref src.Lost)>0){failure="240_PRI_RING_OVERFLOW";break;}
 int fc=front/120,bc=back/120;bool can=front<n*120&&(!bp||fc<bc+2);
 if(can&&(paced?src.Ready(front):(!bp||front==back))){
 int b=front%120;long tt=Now();if(paced)src.Read(front,raw);else raw=src.Template[b];
 scene.FrontParams(b,starts,speed);gpu.Front(raw,starts,speed,b,fc%2);
 long stop=Now();feTicks[fc]+=stop-tt;batches[front,0]=tt;batches[front,1]=stop;
 if(b==119){frontEnd[fc]=stop;if(!bp)ready[fc]=stop;}front++;continue;}
 if(bp&&back<front){
 int b=back%120,s=bc%2;long tt=Now();
 if(!inBlock){long tm=Now();var tab=scene.Model(b);fit[bc]+=Now()-tm;gpu.BeginBP(tab,b,s);inBlock=true;}
 // Finish at each tile boundary so a newly available frontend batch can run.
 gpu.BPTile(pixel,Math.Min(65536,P-pixel),target,Math.Min(3,10-target),b,s);
 pixel+=65536;if(pixel>=P){pixel=0;target+=3;}
 if(!paced&&target<10){while(target<10){gpu.BPTile(pixel,Math.Min(65536,P-pixel),target,Math.Min(3,10-target),b,s);pixel+=65536;if(pixel>=P){pixel=0;target+=3;}}}
 gpu.Finish();bpTicks[bc]+=Now()-tt;
 if(target>=10){target=0;inBlock=false;batches[back,2]=Now();back++;
 if(b==119){long tx=Now();gpu.ReadImage(s,cpu[bc]);ready[bc]=Now();download[bc]=ready[bc]-tx;Console.WriteLine("CPI "+(bc+1)+" ready");}}continue;}
 Thread.Sleep(0);}
 if(paced)src.Drain();long end=Now();
 using(var f=new StreamWriter(Path.Combine(dest,"cpi.csv"))){f.WriteLine("cpi,frontend_batches,bp_blocks,front_work_ms,bp_work_including_fit_ms,fit_ms,d2h_ms,front_tail_ms,post_ms,completed_wall_ms");
 for(int ci=0;ci<n;ci++){int nf=Math.Max(0,Math.Min(120,front-120*ci)),nb=Math.Max(0,Math.Min(120,back-120*ci));long zero=paced?src.Origin:start;long adc=src.End[ci];
 f.WriteLine(string.Join(",",new object[]{ci+1,nf,nb,Ms(feTicks[ci]),Ms(bpTicks[ci]),Ms(fit[ci]),Ms(download[ci]),paced&&frontEnd[ci]>0?Ms(frontEnd[ci]-adc):double.NaN,paced&&ready[ci]>0?Ms(ready[ci]-adc):double.NaN,ready[ci]>0?Ms(ready[ci]-zero):double.NaN}));}}
 using(var f=new StreamWriter(Path.Combine(dest,"batches.csv"))){f.WriteLine("batch,front_start_qpc,front_end_qpc,bp_end_qpc");for(int i=0;i<front;i++)f.WriteLine((i+1)+","+batches[i,0]+","+batches[i,1]+","+batches[i,2]);}
 if(paced){using(var f=new StreamWriter(Path.Combine(dest,"adc.csv"))){f.WriteLine("chunk,qpc,late_ms");for(int i=0;i<src.Published.Length;i++)f.WriteLine((i+1)+","+src.Published[i]+","+(Ms(src.Published[i]-src.Origin)-(i+1)));}}
 if(bp)for(int i=0;i<n;i++)if(ready[i]>0)Bin(Path.Combine(dest,"image_"+(i+1)+".bin"),cpu[i]);
 File.AppendAllText(log,string.Format("device={0}\nmode={1}\nfrequency={2}\nwall_ms={3:F3}\nproduced_chunks={4}\noverwritten_chunks={5}\ncompleted_front_batches={6}\ncompleted_bp_blocks={7}\n{8}\n",gpu.Device,mode,Stopwatch.Frequency,Ms(end-start),src.Produced,src.Lost,front,back,failure==""?"PASS":failure));Console.WriteLine(failure==""?"PASS":failure);return failure==""?0:3;
 }}
}
}
