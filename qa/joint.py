"""Run the same wire assertions with TLS negotiated, without altering the server source."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import psycopg

sys.path.insert(0, str(Path("tests/recovery").resolve()))
import postgres_tls as tls
import native_server
import terminate_backend as term

binary=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as temp:
    p=Path(temp)
    tls.generate_certificates(p)
    flags=["--ssl=on",f"--ssl-cert-file={p / 'server.crt'}",f"--ssl-key-file={p / 'server.key'}"]
    server=native_server.server
    native_server.server=lambda *args: server(*args,options=flags)
    os.environ.update(PGSSLMODE="verify-full", PGSSLROOTCERT=str(p/'ca.crt'))
    print('libpq version',psycopg.pq.version(),flush=True)
    db=p/'manual'
    db.mkdir()
    proc,port,log=tls.start_server(binary,db,flags)
    try:
        with psycopg.connect(host='127.0.0.1',port=port,user='root',password='tls_test_pw',dbname='test',
                             sslmode='verify-full',sslnegotiation='direct',autocommit=True) as conn:
            assert conn.pgconn.ssl_in_use
            assert conn.execute("SELECT 42").fetchone()==(42,)
            print("libpq direct TLS verified",flush=True)
        subprocess.run(["docker","run","--rm","--network=host","-v",str(p/'ca.crt')+":/ca.crt:ro",
                        "-e","PGPASSWORD=tls_test_pw","postgres:17","psql","-XAt",
                        f"host=127.0.0.1 port={port} user=root dbname=test sslmode=verify-full sslrootcert=/ca.crt sslnegotiation=direct",
                        "-c","SELECT 42"], capture_output=False, check=True, timeout=150)
        print("psql 17 direct TLS verified",flush=True)
    finally:
        proc.terminate()
        proc.wait(timeout=10)
        log.close()
    connect = psycopg.connect
    count = 0
    def checked(*args, **kwargs):
        global count
        c = connect(*args, **kwargs)
        if kwargs.get("dbname") == "term_db":
            assert c.pgconn.ssl_in_use
            count += 1
        return c
    psycopg.connect = checked
    term.main(binary)
    assert count > 10, count
    print("passed with verified TLS sessions:", count,flush=True)
