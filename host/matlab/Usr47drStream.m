classdef Usr47drStream < handle
    % sc16 arrays have two rows, I then Q. MATLAB transfers copy into the DLL.
    properties (Access=private)
        Handle
        NextSequence = uint64(0)
    end
    methods
        function obj = Usr47drStream(peer, port, dll)
            if nargin<1, peer='127.0.0.1'; end
            if nargin<2, port=19102; end
            if nargin<3
                root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
                dll=fullfile(root,'build','host','usrp47dr_stream.dll');
            end
            if ~libisloaded('usrp47dr_stream')
                loadlibrary(dll,@usrp47dr_proto,'alias','usrp47dr_stream');
            end
            cfg=libstruct('u47_config');
            cfg.struct_bytes=uint32(72); cfg.abi=uint32(hex2dec('00010000'));
            cfg.queue_blocks=uint32(256); cfg.socket_bytes=uint32(16*1024*1024);
            cfg.tx_cpu=int32(-1); cfg.rx_cpu=int32(-1);
            cfg.peer_ip=peer; cfg.peer_port=uint16(port);
            cfg.target_buffer_bytes=uint64(128*1024*1024);
            handlePointer=libpointer('voidPtrPtr');
            result=calllib('usrp47dr_stream','u47_open',cfg,handlePointer);
            assert(result==0,'u47_open failed, code %d',result);
            obj.Handle=handlePointer.Value;
        end
        function write(obj,iq,timeout)
            if nargin<3, timeout=5; end
            validateattributes(iq,{'int16'},{'2d','nrows',2,'nonempty'});
            assert(size(iq,2)<=2040 && mod(size(iq,2),8)==0,'A block requires 8..2040 samples in multiples of 8');
            pointer=libpointer('int16Ptr',iq(:)); start=tic;
            while true
                result=calllib('usrp47dr_stream','u47_write_sc16',obj.Handle,pointer,uint32(size(iq,2)),obj.NextSequence);
                if result==0, obj.NextSequence=obj.NextSequence+uint64(size(iq,2)); return; end
                assert(result==1,'write failed, code %d',result);
                assert(toc(start)<timeout,'write timeout'); pause(0.001);
            end
        end
        function [iq,sequence,status] = read(obj,timeout)
            if nargin<2, timeout=5; end
            pointer=libpointer('int16Ptr',zeros(4080,1,'int16'));
            count=libpointer('uint32Ptr',uint32(0));
            seq=libpointer('uint64Ptr',uint64(0)); flags=libpointer('uint32Ptr',uint32(0)); start=tic;
            while true
                result=calllib('usrp47dr_stream','u47_read_sc16',obj.Handle,pointer,uint32(2040),count,seq,flags);
                if result==0
                    iq=reshape(pointer.Value(1:double(count.Value)*2),2,[]);
                    sequence=seq.Value; status=flags.Value; return;
                end
                assert(result==1,'read failed, code %d',result);
                assert(toc(start)<timeout,'read timeout'); pause(0.001);
            end
        end
        function stats = stats(obj)
            value=libstruct('u47_stats');
            value.tx_packets=uint64(0);
            result=calllib('usrp47dr_stream','u47_get_stats',obj.Handle,value);
            assert(result==0,'stats failed, code %d',result); stats=get(value);
        end
        function delete(obj)
            if ~isempty(obj.Handle)
                calllib('usrp47dr_stream','u47_close',obj.Handle); obj.Handle=[];
            end
        end
    end
end
