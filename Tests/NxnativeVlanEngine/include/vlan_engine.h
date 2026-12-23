#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

int dm_vlan_config(uint32_t *address, uint32_t *mask);
ssize_t dm_vlan_sendto(int fd, const void *buf, size_t len, int flags, uint32_t address, uint16_t port);
ssize_t dm_vlan_recvfrom(int fd, void *buf, size_t len, int flags, uint32_t *address, uint16_t *port);
int dm_vlan_connect(int fd, uint32_t address, uint16_t port);
int dm_vlan_accepted(int fd, uint32_t *address, uint16_t *port);
int dm_vlan_bind(int fd, uint16_t port);
void dm_vlan_open(int fd);
void dm_vlan_close(int fd);
