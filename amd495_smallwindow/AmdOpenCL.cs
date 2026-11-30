using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
namespace Port495 {
public sealed unsafe class AmdOpenCL: IDisposable {
 const string L="OpenCL.dll";
 [DllImport(L)] static extern int clGetPlatformIDs(uint n,IntPtr[] ids,out uint count);
 [DllImport(L)] static extern int clGetDeviceIDs(IntPtr p,ulong type,uint n,IntPtr[] ids,out uint count);
 [DllImport(L)] static extern int clGetDeviceInfo(IntPtr d,uint param,UIntPtr len,byte[] val,out UIntPtr used);
 [DllImport(L)] static extern IntPtr clCreateContext(IntPtr props,uint n,IntPtr[] dev,IntPtr cb,IntPtr arg,out int err);
 [DllImport(L)] static extern IntPtr clCreateCommandQueue(IntPtr ctx,IntPtr dev,ulong flags,out int err);
 [DllImport(L)] static extern IntPtr clCreateProgramWithSource(IntPtr ctx,uint count,IntPtr[] code,UIntPtr[] lengths,out int err);
 [DllImport(L)] static extern int clBuildProgram(IntPtr prog,uint n,IntPtr[] dev,string options,IntPtr cb,IntPtr data);
 [DllImport(L)] static extern int clGetProgramBuildInfo(IntPtr p,IntPtr d,uint param,UIntPtr len,byte[] val,out UIntPtr used);
 [DllImport(L)] static extern IntPtr clCreateKernel(IntPtr prog,string name,out int err);
 [DllImport(L)] static extern IntPtr clCreateBuffer(IntPtr ctx,ulong flags,UIntPtr len,IntPtr hp,out int err);
 [DllImport(L)] static extern int clSetKernelArg(IntPtr k,uint i,UIntPtr len,IntPtr ptr);
 [DllImport(L)] static extern int clEnqueueNDRangeKernel(IntPtr q,IntPtr k,uint dim,IntPtr offsets,UIntPtr[] global,UIntPtr[] local,uint n,IntPtr waits,IntPtr ev);
 [DllImport(L)] static extern int clEnqueueWriteBuffer(IntPtr q,IntPtr mem,uint block,UIntPtr offset,UIntPtr len,IntPtr data,uint n,IntPtr waits,IntPtr ev);
 [DllImport(L)] static extern int clEnqueueReadBuffer(IntPtr q,IntPtr mem,uint block,UIntPtr offset,UIntPtr len,IntPtr data,uint n,IntPtr waits,IntPtr ev);
 [DllImport(L)] static extern int clFinish(IntPtr q);
 [DllImport(L)] static extern int clReleaseMemObject(IntPtr m);
 [DllImport(L)] static extern int clReleaseKernel(IntPtr k);
 [DllImport(L)] static extern int clReleaseProgram(IntPtr p);
 [DllImport(L)] static extern int clReleaseCommandQueue(IntPtr q);
 [DllImport(L)] static extern int clReleaseContext(IntPtr c);
 static readonly IntPtr Z=IntPtr.Zero;
 static UIntPtr U(long x){return new UIntPtr((ulong)x);}
 static void Check(int e,string s){if(e!=0)throw new InvalidOperationException(s+" OpenCL "+e);}
 static string DeviceName(IntPtr d){var b=new byte[512];UIntPtr used;Check(clGetDeviceInfo(d,0x102B,U(b.Length),b,out used),"device");return Encoding.ASCII.GetString(b).TrimEnd('\0');}
 IntPtr phase; IntPtr ctx,q,prog,raw,starts,vel,part,x1,x2,tw,centers,ramp,data,table,gx,gy;
 IntPtr[] hist=new IntPtr[2],acc=new IntPtr[2];
 readonly Dictionary<string,IntPtr> kernels=new Dictionary<string,IntPtr>();
 readonly List<IntPtr> buffers=new List<IntPtr>();
 const int P=601*601;
 double fs,c,fl,k,tp,df; float gain;
 public string Device {get;private set;}
 public AmdOpenCL(string dir,double[] constants,int[] center,float[] rampValues,double[] x,double[] y){
  uint np;Check(clGetPlatformIDs(0,null,out np),"platforms");var pl=new IntPtr[np];Check(clGetPlatformIDs(np,pl,out np),"platform list");
  IntPtr device=Z;foreach(var p in pl){uint n;if(clGetDeviceIDs(p,4,0,null,out n)!=0)continue;var devices=new IntPtr[n];Check(clGetDeviceIDs(p,4,n,devices,out n),"devices");foreach(var d in devices){var name=DeviceName(d);byte[] vendorId=new byte[4];UIntPtr used;Check(clGetDeviceInfo(d,0x1001,U(4),vendorId,out used),"vendor");Console.WriteLine("OpenCL GPU "+name+" vendor="+BitConverter.ToUInt32(vendorId,0).ToString("X4"));if(BitConverter.ToUInt32(vendorId,0)==0x1002){device=d;Device=name;break;}}if(device!=Z)break;}
  if(device==Z)throw new Exception("No Radeon GPU");if(x.Length!=601||y.Length!=601||center.Length!=10||rampValues.Length!=81920)throw new ArgumentException("scene size");
  fs=constants[0];c=constants[1];fl=constants[2];k=constants[3];tp=constants[4];df=constants[5];gain=(float)constants[6];
  int e;var dev=new[]{device};ctx=clCreateContext(Z,1,dev,Z,Z,out e);Check(e,"context");q=clCreateCommandQueue(ctx,device,0,out e);Check(e,"queue");
  var code=Encoding.ASCII.GetBytes(File.ReadAllText(Path.Combine(dir,"frontend.cl"))+"\n"+File.ReadAllText(Path.Combine(dir,"bp.cl")));
  fixed(byte* ptr=code){prog=clCreateProgramWithSource(ctx,1,new[]{(IntPtr)ptr},new[]{U(code.Length)},out e);Check(e,"source");}
  e=clBuildProgram(prog,1,dev,"-cl-std=CL1.2",Z,Z);
  if(e!=0){var b=new byte[65536];UIntPtr used;clGetProgramBuildInfo(prog,device,0x1183,U(b.Length),b,out used);throw new Exception(Encoding.UTF8.GetString(b).TrimEnd('\0'));}
  foreach(var n in new[]{"phase_lut","window_sum","prepare","transpose512","first_fft","last_crop","ramp_h","bp_tile"}){kernels[n]=clCreateKernel(prog,n,out e);Check(e,n);}
  phase=Alloc(200000*10*8);raw=Alloc(40000000);starts=Alloc(400);vel=Alloc(800);part=Alloc(100*32*8);
  x1=Alloc(100*262144*8);x2=Alloc(100*262144*8);tw=Alloc(262144*8);
  var wave=new float[2*262144];for(int i=0;i<262144;i++){double ph=-2*Math.PI*i/262144;wave[2*i]=(float)Math.Cos(ph);wave[2*i+1]=(float)Math.Sin(ph);}Upload(tw,wave);
  centers=Alloc(40);Upload(centers,center);ramp=Alloc(4096*10*8);Upload(ramp,rampValues);data=Alloc(4096*100*8);table=Alloc(20*100*8);
  gx=Alloc(601*8);gy=Alloc(601*8);Upload(gx,x);Upload(gy,y);
  for(int i=0;i<2;i++){hist[i]=Alloc(4096L*1200*10*8);acc[i]=Alloc(P*10*8);}
 }
 IntPtr Alloc(long len){int e;var m=clCreateBuffer(ctx,1,U(len),Z,out e);Check(e,"allocate "+len);buffers.Add(m);return m;}
 void Upload(IntPtr mem,Array a){Transfer(mem,a,0,false);}
 void Transfer(IntPtr mem,Array a,long off,bool read){
  var h=GCHandle.Alloc(a,GCHandleType.Pinned);
  try{var size=U(Buffer.ByteLength(a));int e=read?clEnqueueReadBuffer(q,mem,1,U(off),size,h.AddrOfPinnedObject(),0,Z,Z):clEnqueueWriteBuffer(q,mem,1,U(off),size,h.AddrOfPinnedObject(),0,Z,Z);Check(e,"buffer transfer");}finally{h.Free();}
 }
 void Run(string name,int[] global,int[] local,params object[] args){
  var h=kernels[name]; for(int i=0;i<args.Length;i++){int e;object v=args[i];if(v is IntPtr){IntPtr a=(IntPtr)v;e=clSetKernelArg(h,(uint)i,U(IntPtr.Size),(IntPtr)(&a));}
  else if(v is int){int a=(int)v;e=clSetKernelArg(h,(uint)i,U(4),(IntPtr)(&a));}
  else if(v is double){double a=(double)v;e=clSetKernelArg(h,(uint)i,U(8),(IntPtr)(&a));}
  else{float a=(float)v;e=clSetKernelArg(h,(uint)i,U(4),(IntPtr)(&a));}Check(e,name+" argument "+i);}
  Check(clEnqueueNDRangeKernel(q,h,(uint)global.Length,Z,Array.ConvertAll(global,a=>U(a)),Array.ConvertAll(local,a=>U(a)),0,Z,Z),name);
 }
 public void Front(byte[] adc,int[] offset,double[] speed,int b,int slot){
  if(adc.Length!=40000000||offset.Length!=100||speed.Length!=100||b<0||b>=120)throw new ArgumentException("batch shape");
  Upload(raw,adc);Upload(starts,offset);Upload(vel,speed);
  Run("window_sum",new[]{32*128,100},new[]{128,1},raw,starts,part);
  for(int lane=0;lane<100;lane++)if(speed[lane]!=speed[lane-lane%10])throw new InvalidOperationException("Velocity varied inside prior refresh");
  Run("phase_lut",new[]{200064,10},new[]{128,1},vel,phase,fs,c,fl,k);
  Run("prepare",new[]{262144,100},new[]{128,1},raw,starts,phase,part,x1,fs,c,fl,k,gain);
  Run("transpose512",new[]{512,512,100},new[]{16,16,1},x1,x2);
  Run("first_fft",new[]{512*100*256},new[]{256},x2,tw);
  Run("transpose512",new[]{512,512,100},new[]{16,16,1},x2,x1);
  Run("last_crop",new[]{512*100*256},new[]{256},x1,tw,centers,hist[slot],b);
  Finish();
 }
 public void BeginBP(double[] frozen,int b,int slot){if(frozen.Length!=2000)throw new ArgumentException("geometry table");
  Upload(table,frozen);Run("ramp_h",new[]{4096,100},new[]{128,1},hist[slot],ramp,data,b);}
 public void BPTile(int first,int count,int t,int nt,int b,int slot){Run("bp_tile",new[]{(count+127)/128*128,nt},new[]{128,1},data,table,acc[slot],gx,gy,first,count,t,b,c,fl,k,tp,df);}
 public void Finish(){Check(clFinish(q),"finish");}
 public void ReadImage(int slot,float[] output){if(output.Length!=P*10*2)throw new ArgumentException("image size");Transfer(acc[slot],output,0,true);}
 public float[] ReadH(int slot,int target,int b){var a=new float[4096*10*2];Transfer(hist[slot],a,(target*1200L+b*10)*4096*8,true);return a;}
 public void Dispose(){foreach(var m in buffers)clReleaseMemObject(m);foreach(var h in kernels.Values)clReleaseKernel(h);if(prog!=Z)clReleaseProgram(prog);if(q!=Z)clReleaseCommandQueue(q);if(ctx!=Z)clReleaseContext(ctx);buffers.Clear();kernels.Clear();prog=q=ctx=Z;}
}
}
