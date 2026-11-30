#pragma OPENCL EXTENSION cl_khr_fp64 : enable
#pragma OPENCL FP_CONTRACT OFF
#define NFFT 262144
#define NF 200000
#define PI2 6.283185307179586476925286766559
inline float2 mul(float2 a,float2 b){return (float2)(a.x*b.x-a.y*b.y,a.x*b.y+a.y*b.x);}
__kernel void window_sum(__global const short* raw,__global const int* starts,__global long* partial){
 int block=get_group_id(0), lane=get_group_id(1), i=get_local_id(0);
 __local long sums[128]; long sum=0;int off=starts[lane]+2000000*(lane%10);
 for(int n=block*128+i;n<NF;n+=128*32)sum+=raw[off+n];
 sums[i]=sum;barrier(CLK_LOCAL_MEM_FENCE);
 for(int s=64;s;s>>=1){if(i<s)sums[i]+=sums[i+s];barrier(CLK_LOCAL_MEM_FENCE);}
 if(i==0)partial[lane*32+block]=sums[0];
}
__kernel void phase_lut(__global const double* velocity,__global float2* phase,double fs,double c,double fl,double k){int n=get_global_id(0),t=get_global_id(1);if(n>=NF)return;double v=velocity[t*10],b=(c-v)/(c+v),time=n/fs,co;double si=sincos(-PI2*(fl*(1-b)*time+0.5*k*(1-b*b)*time*time),&co);phase[t*NF+n]=(float2)((float)co,(float)si);}
__kernel void prepare(__global const short* raw,__global const int* starts,__global const float2* phase,__global const long* partial,__global float2* trans,double fs,double c,double fl,double k,float scale){
 int n=get_global_id(0),lane=get_global_id(1); int wi=get_local_id(0);
 __local float mean;
 if(wi==0){long total=0;for(int j=0;j<32;j++) total+=partial[32*lane+j];mean=(float)((double)total*scale/NF);}
 barrier(CLK_LOCAL_MEM_FENCE);
 float2 out=(float2)(0,0);
 if(n<NF){
 float amp=convert_float(raw[starts[lane]+2000000*(lane%10)+n])*scale-mean;
 out=amp*phase[(lane/10)*NF+n];}
 trans[lane*NFFT+n]=out;
}
// Two 512-point passes. Each local group transforms one dimension of the 512 x 512 factorization.
inline int reverse9(int n){int b=0;for(int j=0;j<9;j++){b=(b<<1)|(n&1);n>>=1;}return b;}
inline void fft_local(__local float2* a,__global const float2* tw,int tid){
 for(int halfsize=1;halfsize<512;halfsize*=2){
   int j=tid%halfsize,lo=2*(tid-j)+j;float2 u=a[lo],v=mul(a[lo+halfsize],tw[j*(NFFT/(2*halfsize))]);
   barrier(CLK_LOCAL_MEM_FENCE);a[lo]=u+v;a[lo+halfsize]=u-v;barrier(CLK_LOCAL_MEM_FENCE);}
}
__kernel void transpose512(__global const float2* src,__global float2* dst){
 __local float2 tile[16][17];int lx=get_local_id(0),ly=get_local_id(1);
 int bx=get_group_id(0)*16,by=get_group_id(1)*16,lane=get_global_id(2);
 tile[ly][lx]=src[lane*NFFT+(by+ly)*512+bx+lx];barrier(CLK_LOCAL_MEM_FENCE);
 dst[lane*NFFT+(bx+ly)*512+by+lx]=tile[lx][ly];
}
__kernel void first_fft(__global float2* rows,__global const float2* tw){
 __local float2 a[512];int j=get_local_id(0),m=get_group_id(0),n1=m%512,off=m*512;
 a[reverse9(j)]=rows[off+j];a[reverse9(j+256)]=rows[off+j+256];barrier(CLK_LOCAL_MEM_FENCE);
 fft_local(a,tw,j);
 rows[off+j]=mul(a[j],tw[n1*j]);rows[off+j+256]=mul(a[j+256],tw[n1*(j+256)]);
}
__kernel void last_crop(__global const float2* rows,__global const float2* tw,__global const int* centers,__global float2* hist,int batch){
 __local float2 a[512];int j=get_local_id(0),m=get_group_id(0),k2=m%512,lane=m/512,target=lane/10,pulse=batch*10+lane%10,off=m*512;
 a[reverse9(j)]=rows[off+j];a[reverse9(j+256)]=rows[off+j+256];barrier(CLK_LOCAL_MEM_FENCE);
 fft_local(a,tw,j);
 for(int q=j;q<512;q+=256){int crop=k2+512*q-centers[target]+2048;
 if(crop>=0&&crop<4096)hist[(target*1200+pulse)*4096+crop]=a[q]*(1.0f/NF);}
}
__kernel void ramp_h(__global const float2* hist,__global const float2* ramp,__global float2* data,int batch){
 int bin=get_global_id(0),lane=get_global_id(1),t=lane/10;
 data[lane*4096+bin]=mul(hist[((1200*t+10*batch+lane%10)*4096)+bin],ramp[t*4096+bin]);}
