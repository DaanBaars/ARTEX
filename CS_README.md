socat TCP-LISTEN:8443,bind=0.0.0.0,reuseaddr,fork TCP:127.0.0.1:443

socat OPENSSL-LISTEN:8443,bind=0.0.0.0,reuseaddr,fork,cert=/Github/cs-codebase/data/certs/development-workstation/cyclesoftware.local.crt,key=/Github/cs-codebase/data/certs/development-workstation/cyclesoftware.local.key,verify=0 TCP:127.0.0.1:443