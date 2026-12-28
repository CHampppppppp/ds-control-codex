import Foundation
import Darwin

/// The reader never performs disk I/O. A bounded reservation prevents async task accumulation.
final class AppOutputCapture {
    private let reader=DispatchQueue(label:"DS Control.output-reader",qos:.utility)
    private let mutex=NSLock()
    private let log:AppLogRecorder
    private var stopping=false
    private let readFD:Int32
    private var savedOut:Int32,savedError:Int32
    private let ended=DispatchGroup()
    var status:String? {log.problem}
    init(root:URL,limit:Int=1048576,copies:Int=5,io:AppLogIO=AppLogIO()) throws {
        log=try AppLogRecorder(root:root,limit:limit,copies:copies,io:io)
        var descriptors:[Int32]=[-1,-1]
        guard pipe(&descriptors)==0 else {throw AppStartError.storage}
        readFD=descriptors[0];savedOut=dup(STDOUT_FILENO);savedError=dup(STDERR_FILENO)
        fflush(stdout);fflush(stderr)
        guard savedOut>=0,savedError>=0,dup2(descriptors[1],STDOUT_FILENO)>=0,dup2(descriptors[1],STDERR_FILENO)>=0 else {
            if savedOut>=0 {_=dup2(savedOut,STDOUT_FILENO);Darwin.close(savedOut)}
            if savedError>=0 {_=dup2(savedError,STDERR_FILENO);Darwin.close(savedError)}
            Darwin.close(descriptors[0]);Darwin.close(descriptors[1]);throw AppStartError.storage
        }
        Darwin.close(descriptors[1])
        _=fcntl(readFD,F_SETFD,FD_CLOEXEC);_=fcntl(savedOut,F_SETFD,FD_CLOEXEC);_=fcntl(savedError,F_SETFD,FD_CLOEXEC)
        ended.enter()
        reader.async { [self] in
            var buffer=[UInt8](repeating:0,count:4096)
            while true {
                let count=Darwin.read(readFD,&buffer,buffer.count)
                if count<0,errno==EINTR {continue}
                if count<=0 {break}
                log.printed(Data(buffer.prefix(count)))
            }
            Darwin.close(readFD);ended.leave()
        }
        record(.started)
    }
    func record(_ event:AppLogEvent) {log.record(event)}
    /// Used by isolated output tests; production exit does not wait for a slow disk.
    func stop(completion:@escaping()->Void) {
        mutex.lock()
        guard !stopping else {mutex.unlock();return}
        stopping=true;mutex.unlock()
        fflush(stdout);fflush(stderr)
        _=dup2(savedOut,STDOUT_FILENO);_=dup2(savedError,STDERR_FILENO)
        Darwin.close(savedOut);Darwin.close(savedError);savedOut = -1;savedError = -1
        ended.notify(queue:log.writer,execute:completion)
    }
}
