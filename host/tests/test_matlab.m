function test_matlab
root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(fullfile(root,'host','matlab'));
stream=Usr47drStream('127.0.0.1',19104);
cleanup=onCleanup(@() delete(stream));
data=reshape(int16(mod(0:4079,8192)*4),2,2040);
for index=0:19
    stream.write(data);
    [output,sequence,status]=stream.read;
    assert(isequal(output,data),'MATLAB data mismatch');
    assert(sequence==uint64(index)*2040,'MATLAB sequence mismatch');
    assert(status==0,'MATLAB status warning');
end
stats=stream.stats;
assert(stats.host_queue_drops==0,'MATLAB receive queue overflow');
fprintf('MATLAB_TEST_PASS blocks=20 samples=40800 exact_compare=1\n');
end
