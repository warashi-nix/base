[
  # keep-sorted start
  "--cap-add=SYS_ADMIN,SETUID,SETGID"
  "--cpus=4"
  "--detach-keys=ctrl-^,ctrl-^"
  "--device=/dev/fuse"
  "--device=/dev/net/tun"
  "--memory=8G"
  "--security-opt=label=disable"
  "--security-opt=seccomp=unconfined"
  "--security-opt=unmask=/proc/*"
  # keep-sorted end
]
