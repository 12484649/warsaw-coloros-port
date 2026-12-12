echo hello %DATE% %TIME% > E:\museeee\task_test.log
wsl -d Ubuntu -u root -- echo wsl_ok >> E:\museeee\task_test.log 2>&1
echo done >> E:\museeee\task_test.log
