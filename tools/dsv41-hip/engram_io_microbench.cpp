// Read-only buffered Engram replay. Mirrors the pool's atomic task queue and two preads/row.
// No cache eviction, device tuning, AIO or writes to model/table files.
#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <fcntl.h>
#include <fstream>
#include <iostream>
#include <mutex>
#include <numeric>
#include <sstream>
#include <stdexcept>
#include <string>
#include <sys/resource.h>
#include <thread>
#include <unistd.h>
#include <unordered_set>
#include <vector>

using Clock=std::chrono::steady_clock;
struct Job {
    int fw,fs; uint64_t bw,bs;size_t rw,rs;
    const std::vector<int64_t>* ids;const std::vector<size_t>* tasks;
    std::vector<uint8_t>* w;std::vector<uint8_t>* s;
    std::atomic<size_t> next{0};std::atomic<bool> failed{false};
};
static bool read_all(int fd,uint8_t* out,size_t n,uint64_t off) {
    while(n){ssize_t got=pread(fd,out,n,off);if(got<0&&errno==EINTR)continue;if(got<=0)return false;out+=got;n-=got;off+=got;}return true;
}
static void work(Job& j) {
    for(;;){size_t t=j.next.fetch_add(1,std::memory_order_relaxed);if(t>=j.tasks->size())break;
        size_t i=(*j.tasks)[t];uint64_t id=(*j.ids)[i];
        if(!read_all(j.fw,j.w->data()+i*j.rw,j.rw,j.bw+id*j.rw)||!read_all(j.fs,j.s->data()+i*j.rs,j.rs,j.bs+id*j.rs))j.failed.store(true);}
}
struct Pool {
    std::mutex mu;std::condition_variable wake,done;std::vector<std::thread> th;
    size_t epoch=0,finished=0;bool stop=false;Job* job=nullptr;
    explicit Pool(size_t n) {for(size_t k=0;k<n;k++)th.emplace_back([this]{size_t seen=0;for(;;){
        std::unique_lock<std::mutex> l(mu);wake.wait(l,[&]{return stop||epoch!=seen;});if(stop)return;
        seen=epoch;Job* j=job;l.unlock();work(*j);l.lock();finished++;done.notify_one();}});}
    void run(Job& j){ {std::lock_guard<std::mutex>l(mu);job=&j;finished=0;epoch++;}wake.notify_all();work(j);
        std::unique_lock<std::mutex>l(mu);done.wait(l,[&]{return finished==th.size();});job=nullptr;
        if(j.failed.load())throw std::runtime_error("pread failed");}
    ~Pool(){ {std::lock_guard<std::mutex>l(mu);stop=true;}wake.notify_all();for(auto& t:th)t.join();}
};
static uint64_t physical_reads(){std::ifstream f("/proc/self/io");std::string k;uint64_t v;while(f>>k>>v)if(k=="read_bytes:")return v;return 0;}
static double cpu_seconds(){rusage u{};getrusage(RUSAGE_SELF,&u);return u.ru_utime.tv_sec+u.ru_stime.tv_sec+(u.ru_utime.tv_usec+u.ru_stime.tv_usec)*1e-6;}
static uint64_t hash(const std::vector<uint8_t>& w,const std::vector<uint8_t>& s){uint64_t h=14695981039346656037ull;for(auto x:w){h^=x;h*=1099511628211ull;}for(auto x:s){h^=x;h*=1099511628211ull;}return h;}
int main(int argc,char** argv)try{
    if(argc!=12)throw std::runtime_error("weight_file base_w row_w scale_file base_s row_s table_rows ids_file workers policy modes_csv");
    std::string policy=argv[10];bool separate=policy.find("-separate")!=std::string::npos;
    int fw=open(argv[1],O_RDONLY|O_CLOEXEC),fs=(!separate&&std::string(argv[1])==argv[4])?fw:open(argv[4],O_RDONLY|O_CLOEXEC);if(fw<0||fs<0)throw std::runtime_error("open failed");
    uint64_t bw=std::stoull(argv[2]),bs=std::stoull(argv[5]),nr=std::stoull(argv[7]);size_t rw=std::stoul(argv[3]),rs=std::stoul(argv[6]),workers=std::stoul(argv[9]);
    if(workers>64||rw>4096||rs>256)throw std::runtime_error("unbounded test");
    if(policy=="random"||policy=="random-separate"){
        if(posix_fadvise(fw,0,0,POSIX_FADV_RANDOM)||posix_fadvise(fs,0,0,POSIX_FADV_RANDOM))throw std::runtime_error("fadvise failed");
    }else if(policy!="normal"&&policy!="normal-separate")throw std::runtime_error("policy");
    std::ifstream f(argv[8],std::ios::binary|std::ios::ate);size_t bytes=f.tellg();if(bytes==0||bytes%8||bytes>8*200000)throw std::runtime_error("ids size");
    std::vector<int64_t> ids(bytes/8);f.seekg(0);f.read(reinterpret_cast<char*>(ids.data()),bytes);if(!f)throw std::runtime_error("ids read");
    for(auto id:ids)if(id<0||uint64_t(id)>=nr)throw std::runtime_error("id out of bounds");
    std::vector<uint8_t> w(ids.size()*rw),s(ids.size()*rs),want_w,want_s;Pool pool(workers);
    std::stringstream list(argv[11]);std::string mode;size_t trial=0;
    while(std::getline(list,mode,',')){
        auto prep=Clock::now();double cpu0=cpu_seconds();std::vector<size_t> order(ids.size());std::iota(order.begin(),order.end(),0);
        if(mode!="original"){
            if(mode=="dedup"){
                std::unordered_set<int64_t> seen;std::vector<size_t> unique;for(auto i:order)if(seen.insert(ids[i]).second)unique.push_back(i);order.swap(unique);
            }else if(mode=="sorted"||mode=="striped"){
                std::sort(order.begin(),order.end(),[&](size_t a,size_t b){return ids[a]<ids[b]||(ids[a]==ids[b]&&a<b);});
                order.erase(std::unique(order.begin(),order.end(),[&](size_t a,size_t b){return ids[a]==ids[b];}),order.end());
                if(mode=="striped"){
                    std::vector<size_t> spread;size_t width=64,per=(order.size()+width-1)/width;
                    for(size_t j=0;j<per;j++)for(size_t k=0;k<width;k++)if(k*per+j<order.size())spread.push_back(order[k*per+j]);order.swap(spread);
                }
            }else throw std::runtime_error("mode");
        }
        auto prepared=Clock::now();uint64_t before=physical_reads();Job j{fw,fs,bw,bs,rw,rs,&ids,&order,&w,&s};pool.run(j);
        auto read_done=Clock::now();
        if(mode!="original"){
            // Restore repeated IDs to the first occurrence; never read duplicate destinations concurrently.
            std::vector<size_t> sorted(ids.size());std::iota(sorted.begin(),sorted.end(),0);
            std::sort(sorted.begin(),sorted.end(),[&](size_t a,size_t b){return ids[a]<ids[b]||(ids[a]==ids[b]&&a<b);});
            size_t src=sorted[0];for(size_t k=1;k<sorted.size();k++){
                size_t i=sorted[k];if(ids[i]!=ids[src])src=i;else{
                    std::memcpy(w.data()+i*rw,w.data()+src*rw,rw);std::memcpy(s.data()+i*rs,s.data()+src*rs,rs);}}
        }
        auto end=Clock::now();uint64_t physical=physical_reads()-before;double cpu=cpu_seconds()-cpu0;
        bool equal=trial==0||(w==want_w&&s==want_s);if(!equal)throw std::runtime_error("output mismatch");if(trial==0){want_w=w;want_s=s;}
        auto ms=[](auto a,auto b){return std::chrono::duration<double,std::milli>(b-a).count();};
        std::cout<<"{\"mode\":\""<<mode<<"\",\"policy\":\""<<argv[10]<<"\",\"trial\":"<<trial++<<",\"shared_descriptor\":"<<(fw==fs?"true":"false")<<",\"workers\":"<<workers
          <<",\"rows\":"<<ids.size()<<",\"read_rows\":"<<order.size()<<",\"physical_read_bytes\":"<<physical
          <<",\"logical_read_bytes\":"<<order.size()*(rw+rs)<<",\"prepare_ms\":"<<ms(prep,prepared)
          <<",\"read_ms\":"<<ms(prepared,read_done)<<",\"restore_ms\":"<<ms(read_done,end)<<",\"total_ms\":"<<ms(prep,end)
          <<",\"cpu_seconds\":"<<cpu<<",\"output_fnv64\":"<<hash(w,s)<<",\"exact_within_invocation\":true}"<<std::endl;
    }
    if(fs!=fw)close(fs);close(fw);return 0;
}catch(const std::exception& e){std::cerr<<e.what()<<std::endl;return 1;}
