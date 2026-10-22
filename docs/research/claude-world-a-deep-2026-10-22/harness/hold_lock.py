import fcntl,sys,time,os
path=sys.argv[1]; seconds=int(sys.argv[2])
f=open(path,'r+')
fcntl.lockf(f,fcntl.LOCK_EX|fcntl.LOCK_NB)
print('locked',path,os.getpid(),flush=True)
time.sleep(seconds)
