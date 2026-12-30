// The graphics card of a program without a browser. Vulkan has it: its library
// is looked for when the program starts, and without it the cores run all.

// ---- what is used of Vulkan 1.1, as its header has it ----------------------

typedef struct VkInstance_T *VkInstance;
typedef struct VkPhysicalDevice_T *VkPhysicalDevice;
typedef struct VkDevice_T *VkDevice;
typedef struct VkQueue_T *VkQueue;
typedef struct VkCommandBuffer_T *VkCommandBuffer;
typedef uint64_t VkHandle; // the others, on every system
typedef uint64_t VkDeviceSize;

enum { // the first number of a structure
  APPLICATION_INFO = 0,
  INSTANCE_CREATE_INFO = 1,
  DEVICE_QUEUE_CREATE_INFO = 2,
  DEVICE_CREATE_INFO = 3,
  SUBMIT_INFO = 4,
  MEMORY_ALLOCATE_INFO = 5,
  FENCE_CREATE_INFO = 8,
  QUERY_POOL_CREATE_INFO = 11,
  BUFFER_CREATE_INFO = 12,
  SHADER_MODULE_CREATE_INFO = 16,
  PIPELINE_SHADER_STAGE_CREATE_INFO = 18,
  COMPUTE_PIPELINE_CREATE_INFO = 29,
  PIPELINE_LAYOUT_CREATE_INFO = 30,
  DESCRIPTOR_SET_LAYOUT_CREATE_INFO = 32,
  DESCRIPTOR_POOL_CREATE_INFO = 33,
  DESCRIPTOR_SET_ALLOCATE_INFO = 34,
  WRITE_DESCRIPTOR_SET = 35,
  COMMAND_POOL_CREATE_INFO = 39,
  COMMAND_BUFFER_ALLOCATE_INFO = 40,
  COMMAND_BUFFER_BEGIN_INFO = 42,
  MEMORY_BARRIER = 46,
  INTEGER_DOT_PRODUCT_FEATURES = 1000280000,
  FEATURES_2 = 1000059000,
  PROPERTIES_2 = 1000059001,
  SMALL_NUMBERS_FEATURES = 1000082000,
  HALVES_FEATURES = 1000083000,
  SUBGROUP_SIZE_PROPERTIES = 1000225000,
  SUBGROUP_SIZE = 1000225001,
  SUBGROUP_SIZE_FEATURES = 1000225002,
  MEMORY_MODEL_FEATURES = 1000211000,
  GRID_FEATURES = 1000506000,
  GRID_PROPERTIES = 1000506001,
};
enum { VK_1_1 = 1 << 22 | 1 << 12 };
enum { INTEGRATED = 1, DISCRETE = 2, VIRTUAL = 3, SOFTWARE = 4 };           // what a device is
enum { GRAPHICS = 1, COMPUTE = 2 };                                        // what a queue does
enum { ON_CARD = 1, SEEN = 2, COHERENT = 4, CACHED = 8 };                  // what a memory is
enum { COPY_FROM = 1, COPY_TO = 2, UNIFORM = 0x10, STORAGE = 0x20 };       // what a buffer is for
enum { A_UNIFORM = 6, A_STORAGE = 7 };                                     // what a loop sees of it
enum { IN_COMPUTE = 0x20, BASE = 0x10, AGAIN = 2, ONCE = 1, WHOLE_GROUPS = 2 };
enum { AT_START = 1, AT_COMPUTE = 0x800, AT_COPY = 0x1000, AT_HOST = 0x4000, AT_END = 0x2000 }; // the steps
// What a loop or a copy does, and what the cores do.
enum { LOOP_READS = 0x828, LOOP_WRITES = 0x1040, HOST_READS = 0x2000 };

typedef struct {
  int32_t type; const void *next; const char *name; uint32_t version; const char *engine;
  uint32_t engine_version, api;
} VkApplicationInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags; const VkApplicationInfo *program; uint32_t layers;
  const char *const *layer_names; uint32_t extensions; const char *const *extension_names;
} VkInstanceCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags, family, count; const float *priorities;
} VkDeviceQueueCreateInfo;
typedef struct { uint32_t robust, others[54]; } VkPhysicalDeviceFeatures;
typedef struct { int32_t type; void *next; uint32_t on; } VkPhysicalDeviceShaderIntegerDotProductFeatures;
typedef struct { int32_t type; void *next; VkPhysicalDeviceFeatures features; } VkPhysicalDeviceFeatures2;
typedef struct { int32_t type; void *next; uint32_t halves, bytes; } VkPhysicalDeviceShaderFloat16Int8Features;
typedef struct { int32_t type; void *next; uint32_t on, others[3]; } VkPhysicalDevice16BitStorageFeatures;
typedef struct { int32_t type; void *next; uint32_t on, whole; } VkPhysicalDeviceSubgroupSizeControlFeatures;
typedef struct {
  int32_t type; void *next; uint32_t least, most, groups, stages;
} VkPhysicalDeviceSubgroupSizeControlProperties;
typedef struct { int32_t type; const void *next; uint32_t size; } VkPipelineShaderStageRequiredSubgroupSizeCreateInfo;
typedef struct { int32_t type; void *next; uint32_t on, others[2]; } VkPhysicalDeviceVulkanMemoryModelFeatures;
typedef struct { int32_t type; void *next; uint32_t on, robust; } VkPhysicalDeviceCooperativeMatrixFeaturesKHR;
typedef struct {
  int32_t type; void *next; uint32_t rows, columns, middle; int32_t left, right, sums, answer;
  uint32_t saturates; int32_t scope;
} VkCooperativeMatrixPropertiesKHR;
typedef struct { char name[256]; uint32_t version; } VkExtensionProperties;
typedef struct {
  int32_t type; const void *next; uint32_t flags, queues; const VkDeviceQueueCreateInfo *queue;
  uint32_t layers; const char *const *layer_names; uint32_t extensions;
  const char *const *extension_names; const VkPhysicalDeviceFeatures *features;
} VkDeviceCreateInfo;
typedef struct {
  uint32_t images[6], uniform_range, storage_range, constants, allocations, samplers;
  VkDeviceSize granularity, sparse;
  uint32_t sets, stage_samplers, stage_uniforms, stage_storages, stage_others[3], stage_all;
  uint32_t set_samplers, set_uniforms, set_moving_uniforms, set_storages, set_others[4];
  uint32_t more[74]; float tick; uint32_t rest[19]; // `tick`: the nanoseconds of a time
} VkPhysicalDeviceLimits;
typedef struct {
  uint32_t api, driver, vendor, device, kind; char name[256]; uint8_t cache[16];
  VkPhysicalDeviceLimits limits; uint32_t sparse[5];
} VkPhysicalDeviceProperties;
typedef struct { int32_t type; void *next; VkPhysicalDeviceProperties of; } VkPhysicalDeviceProperties2;
typedef struct {
  uint32_t types; struct { uint32_t flags, heap; } type[32]; uint32_t heaps;
  struct { VkDeviceSize size; uint32_t flags; } heap[16];
} VkPhysicalDeviceMemoryProperties;
typedef struct { uint32_t flags, count, clock, image[3]; } VkQueueFamilyProperties;
typedef struct {
  int32_t type; const void *next; uint32_t flags; VkDeviceSize size;
  uint32_t usage, sharing, families; const uint32_t *family;
} VkBufferCreateInfo;
typedef struct { VkDeviceSize size, alignment; uint32_t types; } VkMemoryRequirements;
typedef struct { int32_t type; const void *next; VkDeviceSize size; uint32_t kind; } VkMemoryAllocateInfo;
typedef struct { uint32_t binding, kind, count, stages; const void *samplers; } VkDescriptorSetLayoutBinding;
typedef struct {
  int32_t type; const void *next; uint32_t flags, count;
  const VkDescriptorSetLayoutBinding *bindings;
} VkDescriptorSetLayoutCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags, count; const VkHandle *sets; uint32_t constants;
  const void *constant;
} VkPipelineLayoutCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags; size_t size; const uint32_t *code;
} VkShaderModuleCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags, stage; VkHandle module; const char *name;
  const void *constants;
} VkPipelineShaderStageCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t flags; VkPipelineShaderStageCreateInfo stage;
  VkHandle layout, base; int32_t base_index;
} VkComputePipelineCreateInfo;
typedef struct { uint32_t kind, count; } VkDescriptorPoolSize;
typedef struct {
  int32_t type; const void *next; uint32_t flags, sets, count; const VkDescriptorPoolSize *sizes;
} VkDescriptorPoolCreateInfo;
typedef struct {
  int32_t type; const void *next; VkHandle pool; uint32_t count; const VkHandle *layouts;
} VkDescriptorSetAllocateInfo;
typedef struct { VkHandle buffer; VkDeviceSize from, size; } VkDescriptorBufferInfo;
typedef struct {
  int32_t type; const void *next; VkHandle set; uint32_t binding, element, count, kind;
  const void *images; const VkDescriptorBufferInfo *buffers; const void *views;
} VkWriteDescriptorSet;
typedef struct { int32_t type; const void *next; uint32_t flags, family; } VkCommandPoolCreateInfo;
typedef struct { int32_t type; const void *next; VkHandle pool; uint32_t level, count; } VkCommandBufferAllocateInfo;
typedef struct { int32_t type; const void *next; uint32_t flags; const void *outer; } VkCommandBufferBeginInfo;
typedef struct { int32_t type; const void *next; uint32_t from, to; } VkMemoryBarrier;
typedef struct { VkDeviceSize from, to, size; } VkBufferCopy;
typedef struct { int32_t type; const void *next; uint32_t flags; } VkFenceCreateInfo;
typedef struct { int32_t type; const void *next; uint32_t flags, kind, count, others; } VkQueryPoolCreateInfo;
typedef struct {
  int32_t type; const void *next; uint32_t waits; const VkHandle *wait; const uint32_t *stages;
  uint32_t count; const VkCommandBuffer *commands; uint32_t signals; const VkHandle *signal;
} VkSubmitInfo;

#ifdef _WIN32
#define VK_CALL __stdcall
#else
#define VK_CALL
#endif
// The functions, with the type of what they answer: 0 when all went well.
#define VULKAN(F) \
  F(int32_t, vkEnumerateInstanceVersion, uint32_t *) \
  F(int32_t, vkCreateInstance, const VkInstanceCreateInfo *, const void *, VkInstance *) \
  F(int32_t, vkEnumeratePhysicalDevices, VkInstance, uint32_t *, VkPhysicalDevice *) \
  F(void, vkGetPhysicalDeviceProperties, VkPhysicalDevice, VkPhysicalDeviceProperties *) \
  F(void, vkGetPhysicalDeviceMemoryProperties, VkPhysicalDevice, VkPhysicalDeviceMemoryProperties *) \
  F(void, vkGetPhysicalDeviceQueueFamilyProperties, VkPhysicalDevice, uint32_t *, VkQueueFamilyProperties *) \
  F(void, vkGetPhysicalDeviceFeatures2, VkPhysicalDevice, VkPhysicalDeviceFeatures2 *) \
  F(void, vkGetPhysicalDeviceProperties2, VkPhysicalDevice, VkPhysicalDeviceProperties2 *) \
  F(void *, vkGetInstanceProcAddr, VkInstance, const char *) \
  F(int32_t, vkEnumerateDeviceExtensionProperties, VkPhysicalDevice, const char *, uint32_t *, \
    VkExtensionProperties *) \
  F(int32_t, vkCreateDevice, VkPhysicalDevice, const VkDeviceCreateInfo *, const void *, VkDevice *) \
  F(void, vkDestroyDevice, VkDevice, const void *) \
  F(void, vkDestroyInstance, VkInstance, const void *) \
  F(void, vkGetDeviceQueue, VkDevice, uint32_t, uint32_t, VkQueue *) \
  F(int32_t, vkCreateBuffer, VkDevice, const VkBufferCreateInfo *, const void *, VkHandle *) \
  F(void, vkDestroyBuffer, VkDevice, VkHandle, const void *) \
  F(void, vkGetBufferMemoryRequirements, VkDevice, VkHandle, VkMemoryRequirements *) \
  F(int32_t, vkAllocateMemory, VkDevice, const VkMemoryAllocateInfo *, const void *, VkHandle *) \
  F(void, vkFreeMemory, VkDevice, VkHandle, const void *) \
  F(int32_t, vkBindBufferMemory, VkDevice, VkHandle, VkHandle, VkDeviceSize) \
  F(int32_t, vkMapMemory, VkDevice, VkHandle, VkDeviceSize, VkDeviceSize, uint32_t, void **) \
  F(int32_t, vkCreateDescriptorSetLayout, VkDevice, const VkDescriptorSetLayoutCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkCreatePipelineLayout, VkDevice, const VkPipelineLayoutCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkCreateShaderModule, VkDevice, const VkShaderModuleCreateInfo *, const void *, VkHandle *) \
  F(void, vkDestroyShaderModule, VkDevice, VkHandle, const void *) \
  F(int32_t, vkCreateComputePipelines, VkDevice, VkHandle, uint32_t, const VkComputePipelineCreateInfo *, \
    const void *, VkHandle *) \
  F(int32_t, vkCreateDescriptorPool, VkDevice, const VkDescriptorPoolCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkAllocateDescriptorSets, VkDevice, const VkDescriptorSetAllocateInfo *, VkHandle *) \
  F(void, vkUpdateDescriptorSets, VkDevice, uint32_t, const VkWriteDescriptorSet *, uint32_t, const void *) \
  F(int32_t, vkCreateCommandPool, VkDevice, const VkCommandPoolCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkAllocateCommandBuffers, VkDevice, const VkCommandBufferAllocateInfo *, VkCommandBuffer *) \
  F(int32_t, vkBeginCommandBuffer, VkCommandBuffer, const VkCommandBufferBeginInfo *) \
  F(int32_t, vkEndCommandBuffer, VkCommandBuffer) \
  F(void, vkCmdBindPipeline, VkCommandBuffer, uint32_t, VkHandle) \
  F(void, vkCmdBindDescriptorSets, VkCommandBuffer, uint32_t, VkHandle, uint32_t, uint32_t, const VkHandle *, \
    uint32_t, const uint32_t *) \
  F(void, vkCmdDispatchBase, VkCommandBuffer, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t) \
  F(void, vkCmdCopyBuffer, VkCommandBuffer, VkHandle, VkHandle, uint32_t, const VkBufferCopy *) \
  F(void, vkCmdPipelineBarrier, VkCommandBuffer, uint32_t, uint32_t, uint32_t, uint32_t, \
    const VkMemoryBarrier *, uint32_t, const void *, uint32_t, const void *) \
  F(int32_t, vkCreateFence, VkDevice, const VkFenceCreateInfo *, const void *, VkHandle *) \
  F(int32_t, vkGetFenceStatus, VkDevice, VkHandle) \
  F(int32_t, vkWaitForFences, VkDevice, uint32_t, const VkHandle *, uint32_t, uint64_t) \
  F(int32_t, vkResetFences, VkDevice, uint32_t, const VkHandle *) \
  F(int32_t, vkCreateQueryPool, VkDevice, const VkQueryPoolCreateInfo *, const void *, VkHandle *) \
  F(void, vkCmdResetQueryPool, VkCommandBuffer, VkHandle, uint32_t, uint32_t) \
  F(void, vkCmdWriteTimestamp, VkCommandBuffer, uint32_t, VkHandle, uint32_t) \
  F(int32_t, vkGetQueryPoolResults, VkDevice, VkHandle, uint32_t, uint32_t, size_t, void *, VkDeviceSize, uint32_t) \
  F(int32_t, vkQueueSubmit, VkQueue, uint32_t, const VkSubmitInfo *, VkHandle)
#define DECLARE(answer, name, ...) static answer(VK_CALL *name)(__VA_ARGS__);
VULKAN(DECLARE)

// ---- the card --------------------------------------------------------------

// The code of a loop. The compiler makes a table of them.
typedef struct {
  // Four of them, or NULL when there is no such one: the usual code, and the same
  // for a card that is below `FOURS`, from `HALVES`, and from `GRIDS`.
  const uint32_t *code[4];
  int32_t size[4]; // of the code, in bytes
  int32_t words;  // how many numbers `u` has
  int32_t tile;   // the side of the tiles of a loop on rows and columns, or 0
  int32_t arrays; // how many it receives
  const char *place; // the file and the line
} ZKernel;
enum { USUAL, PLAIN, WITH_HALVES, WITH_GRIDS };
// What a card can do. Each one also does what those before it do.
enum {
  FOURS = 1, // to multiply four numbers of 8 bits at a time
  HALVES,    // to have numbers of 16 bits in its memory
  GRIDS,     // to multiply matrices of `GRID` by `GRID`, in groups of `LANES` turns
};
enum { GRID = 16, LANES = 32 };
// How many lists of loops the card can have, and how many loops one can have.
enum { LISTS = 4, EACH = 32, QUEUE = LISTS * EACH };
enum { GROUP = 64, SIDE = 8 }; // how many turns run together, and the same in rows and columns

typedef struct {
  VkHandle buffer, memory;
  char *seen;
  uint64_t size;
  int32_t cached;
  uint32_t last; // the last list that uses it
  uint32_t wrote, read; // the last steps that did, as `step` counts them
} ZRoom;
// What became of the code of a loop, and how many nanoseconds a group takes.
enum { SCALARS = 24, SIZES = 8 };
// How long a loop takes: its time depends on the numbers of the program.
typedef struct {
  double pace;             // nanoseconds for one group, or 0
  uint32_t with[SCALARS];  // the numbers when that was measured
} ZPace;
typedef struct {
  _Atomic int made;
  VkHandle pipeline;
  ZPace of[SIZES]; // for the last sizes that it had
  int32_t size, next; // the one of now, and the one to forget next
  double took;             // the nanoseconds that the clock of the card saw
  int32_t times;           // for how many loops
  uint32_t runs;           // of all that ran
} ZMade;
enum { WAITS, GOOD, BAD };

static struct {
  VkInstance instance;
  VkDevice device;
  VkQueue queue;
  VkPhysicalDeviceProperties about;
  VkPhysicalDeviceMemoryProperties memory;
  uint32_t arrays; // how many the code of a loop can have
  VkHandle layout;
  // The loops go there by lists, one after the other: to send one takes a while.
  // Each loop has a slot, for its numbers and its arrays.
  struct { VkCommandBuffer todo; VkHandle done; int32_t loops; double takes; } lists[LISTS];
  VkCommandBuffer todo; // the list that is being written, or NULL
  int32_t list, sent;   // its number, and how many before it are not known to be done
  uint32_t nth;         // how many lists there were
  uint32_t step;        // how many times all that comes after had to wait
  double cost;          // about how many nanoseconds the system takes to send one
  int32_t slot;
  VkHandle sets[QUEUE];
  uint64_t wide; // what the numbers of a loop take, in `numbers`
  // What the loops read and answer, the arrays, a copy of those that they may
  // spoil, and what goes there and comes back.
  ZRoom numbers, flag, held[PLACES], spare[USES], go, come;
  int32_t can;  // up to which one of `FOURS`, `HALVES` and `GRIDS`
  int32_t lost; // it does not answer any more
  // When each loop began and ended, if the card has a clock.
  int32_t ticks;
  VkHandle clock;
  int32_t kernel, of[QUEUE], timed[QUEUE], sizes[QUEUE];
  double groups[QUEUE]; // or 0 when it does not say how long a group takes
  double busy, idle, from, last;
} z_vk;

static const ZKernel *z_kernels;
static int32_t z_kernel_count;
// Those that multiply matrices come after all the others.
static ZMade z_made[2 * KERNELS];
static const ZKernel *kernel_of(int32_t k) { return &z_kernels[k % z_kernel_count]; }
static _Atomic int z_open;       // 0 at first, then one of these
enum { OPENING = 1, OPEN_CARD, NO_CARD };
static _Atomic int z_wanted;     // the loop that the program waits for
static _Atomic int z_leaving;    // the program ends
static _Atomic int z_taken;      // a thread has the card
static _Thread_local int z_mine; // and it is this one
// How many arrays the library keeps there. Who has the card counts them as its own.
static _Atomic int z_left;
static ZThread z_opener;
static int z_opens; // it was started
static int z_waits, z_software, z_apart, z_plain, z_tiles, z_each, z_times, z_says; // what ZEUS_CARD asks for

// ---- its memory ------------------------------------------------------------

static int wait_for(const ZRoom *r);
static void drop(ZRoom *r) {
  if (r->buffer) wait_for(r);
  if (r->buffer) vkDestroyBuffer(z_vk.device, r->buffer, NULL);
  if (r->memory) vkFreeMemory(z_vk.device, r->memory, NULL);
  *r = (ZRoom){0};
}

static int allocate(ZRoom *r, const VkMemoryRequirements *of, uint32_t kind) {
  VkMemoryAllocateInfo info = {MEMORY_ALLOCATE_INFO, NULL, of->size, kind};
  uint32_t flags = z_vk.memory.type[kind].flags;
  if (vkAllocateMemory(z_vk.device, &info, NULL, &r->memory)) return r->memory = 0, 0;
  void *seen = NULL;
  if (vkBindBufferMemory(z_vk.device, r->buffer, r->memory, 0) ||
      (flags & SEEN && flags & COHERENT && vkMapMemory(z_vk.device, r->memory, 0, UINT64_MAX, 0, &seen))) {
    vkFreeMemory(z_vk.device, r->memory, NULL);
    return r->memory = 0, 0;
  }
  r->seen = seen, r->cached = (flags & CACHED) != 0;
  return 1;
}

// Makes room for `size` bytes, unless there is. The memory has all of `needs`,
// and the first that can of the rest.
static int buffer(ZRoom *r, uint64_t size, uint32_t needs, const uint32_t *nice) {
  if (size < 16) size = 16;
  if (r->size >= size && r->size / 2 <= size) return 1;
  drop(r);
  VkBufferCreateInfo info = {BUFFER_CREATE_INFO, .size = size, .usage = COPY_FROM | COPY_TO | UNIFORM | STORAGE};
  VkMemoryRequirements of;
  if (vkCreateBuffer(z_vk.device, &info, NULL, &r->buffer)) return r->buffer = 0, 0;
  vkGetBufferMemoryRequirements(z_vk.device, r->buffer, &of);
  uint32_t tried = 0;
  for (;; nice++) {
    for (uint32_t i = 0; i < z_vk.memory.types; i++) {
      uint32_t flags = z_vk.memory.type[i].flags, all = needs | *nice;
      // The other kinds are for who asks for them when it opens the card.
      if (!(of.types >> i & 1) || tried >> i & 1 || (flags & all) != all || flags > 15) continue;
      // A small window on the memory of the card, that all programs share.
      if (flags & ON_CARD && flags & SEEN && z_vk.memory.heap[z_vk.memory.type[i].heap].size <= 256 << 20) continue;
      tried |= 1u << i;
      if (allocate(r, &of, i)) return r->size = size, 1;
    }
    if (!*nice) break;
  }
  drop(r);
  return 0;
}
static int buffer_there(ZRoom *r, uint64_t size) {
  // A card in the processor has no memory of its own: the cores then read the
  // same bytes, and nothing has to come back.
  static const uint32_t far_nice[] = {ON_CARD | SEEN | COHERENT, ON_CARD, 0};
  static const uint32_t near_nice[] = {SEEN | COHERENT | CACHED, 0};
  uint32_t kind = z_vk.about.kind;
  int made = buffer(r, size, 0, kind == INTEGRATED || kind == SOFTWARE ? near_nice : far_nice);
  if (z_apart) r->seen = NULL, r->cached = 0; // to test here what other cards do
  return made;
}
static int buffer_here(ZRoom *r, uint64_t size) {
  static const uint32_t nice[] = {CACHED, 0};
  return buffer(r, size, SEEN | COHERENT, nice);
}

// ---- to start --------------------------------------------------------------

static int find_card(VkInstance instance, VkPhysicalDevice *to) {
  VkPhysicalDevice all[16];
  uint32_t count = 16;
  int best = 0;
  if (vkEnumeratePhysicalDevices(instance, &count, all) < 0) return 0;
  for (uint32_t i = 0; i < count; i++) {
    VkPhysicalDeviceProperties about;
    vkGetPhysicalDeviceProperties(all[i], &about);
    int good = about.kind == DISCRETE ? 4 : about.kind == INTEGRATED ? 3 : about.kind == VIRTUAL ? 2 : 1;
    if (about.kind == SOFTWARE) good = z_software; // the cores do as well without it
    if (about.api < VK_1_1 || good <= best) continue;
    best = good, *to = all[i], z_vk.about = about;
  }
  return best;
}

// A queue that only computes leaves the screen to the other programs.
static int find_queue(VkPhysicalDevice card, uint32_t *to) {
  VkQueueFamilyProperties all[16];
  uint32_t count = 16;
  int best = 0;
  vkGetPhysicalDeviceQueueFamilyProperties(card, &count, all);
  for (uint32_t i = 0; i < count; i++) {
    int good = !(all[i].flags & COMPUTE) || !all[i].count ? 0 : all[i].flags & GRAPHICS ? 1 : 2;
    if (good > best) best = good, *to = i, z_vk.ticks = all[i].clock > 0;
  }
  return best;
}

// What to ask of a card, each one from what it has to do.
static const struct { int32_t can; const char *name; } z_extensions[] = {
    {FOURS, "VK_KHR_shader_integer_dot_product"}, {HALVES, "VK_KHR_shader_float16_int8"},
    {GRIDS, "VK_EXT_subgroup_size_control"},      {GRIDS, "VK_KHR_vulkan_memory_model"},
    {GRIDS, "VK_KHR_cooperative_matrix"},
};
enum { EXTENSIONS = sizeof z_extensions / sizeof *z_extensions };
static struct {
  VkPhysicalDeviceFeatures2 all;
  VkPhysicalDeviceShaderIntegerDotProductFeatures fours;
  VkPhysicalDeviceShaderFloat16Int8Features small;
  VkPhysicalDevice16BitStorageFeatures halves;
  VkPhysicalDeviceSubgroupSizeControlFeatures lanes;
  VkPhysicalDeviceVulkanMemoryModelFeatures memory;
  VkPhysicalDeviceCooperativeMatrixFeaturesKHR grids;
} z_asks = {
    .all = {.type = FEATURES_2},
    .fours = {.type = INTEGER_DOT_PRODUCT_FEATURES},
    .small = {.type = SMALL_NUMBERS_FEATURES},
    .halves = {.type = HALVES_FEATURES},
    .lanes = {.type = SUBGROUP_SIZE_FEATURES},
    .memory = {.type = MEMORY_MODEL_FEATURES},
    .grids = {.type = GRID_FEATURES},
};
// The list of what comes with one of `FOURS`, `HALVES` and `GRIDS`.
static void ask_for(int32_t can) {
  z_asks.all.next = can >= FOURS ? &z_asks.fours : NULL;
  z_asks.fours.next = can >= HALVES ? &z_asks.small : NULL;
  z_asks.small.next = &z_asks.halves;
  z_asks.halves.next = can >= GRIDS ? &z_asks.lanes : NULL;
  z_asks.lanes.next = &z_asks.memory, z_asks.memory.next = &z_asks.grids;
}

// Does the card multiply matrices of these sizes, with groups of `LANES` turns?
static int has_grids(VkPhysicalDevice card) {
  VkPhysicalDeviceSubgroupSizeControlProperties size = {.type = SUBGROUP_SIZE_PROPERTIES};
  VkPhysicalDeviceProperties2 about = {.type = PROPERTIES_2, .next = &size};
  vkGetPhysicalDeviceProperties2(card, &about);
  if (size.least > LANES || size.most < LANES || !(size.stages & IN_COMPUTE)) return 0;
  typedef int32_t(VK_CALL * List)(VkPhysicalDevice, uint32_t *, VkCooperativeMatrixPropertiesKHR *);
  List list = (List)vkGetInstanceProcAddr(z_vk.instance, "vkGetPhysicalDeviceCooperativeMatrixPropertiesKHR");
  VkCooperativeMatrixPropertiesKHR all[64];
  uint32_t count = 64;
  for (uint32_t i = 0; i < count; i++) all[i] = (VkCooperativeMatrixPropertiesKHR){.type = GRID_PROPERTIES};
  if (!list || list(card, &count, all) < 0) return 0;
  enum { F16 = 0, F32 = 1, I8 = 3, I32 = 5, IN_SUBGROUP = 3 };
  int halves = 0, bytes = 0;
  for (uint32_t i = 0; i < count; i++) {
    const VkCooperativeMatrixPropertiesKHR *g = &all[i];
    if (g->rows != GRID || g->columns != GRID || g->middle != GRID || g->scope != IN_SUBGROUP || g->saturates) continue;
    halves |= g->left == F16 && g->right == F16 && g->sums == F32 && g->answer == F32;
    bytes |= g->left == I8 && g->right == I8 && g->sums == I32 && g->answer == I32;
  }
  return halves && bytes;
}

// What the card can do of what the loops would use.
static int32_t abilities(VkPhysicalDevice card) {
  int32_t can = 0;
  for (int32_t i = 0; i < z_kernel_count; i++) {
    const uint32_t *const *code = z_kernels[i].code;
    int32_t would = code[WITH_GRIDS] ? GRIDS : code[WITH_HALVES] ? HALVES : code[PLAIN] ? FOURS : 0;
    if (would > can) can = would;
  }
  if (z_tiles && can > HALVES) can = HALVES;
  if (z_plain || !can) return 0;
  uint32_t count = 0;
  if (vkEnumerateDeviceExtensionProperties(card, NULL, &count, NULL) || !count) return 0;
  VkExtensionProperties *all = malloc(count * sizeof *all);
  if (!all || vkEnumerateDeviceExtensionProperties(card, NULL, &count, all) < 0) count = 0;
  for (int e = 0; e < EXTENSIONS; e++) {
    int found = 0;
    for (uint32_t i = 0; i < count && !found; i++) found = !strcmp(all[i].name, z_extensions[e].name);
    if (!found && can >= z_extensions[e].can) can = z_extensions[e].can - 1;
  }
  free(all);
  ask_for(can);
  vkGetPhysicalDeviceFeatures2(card, &z_asks.all);
  if (can >= GRIDS && !(z_asks.lanes.on && z_asks.lanes.whole && z_asks.memory.on && z_asks.grids.on &&
                        z_asks.small.bytes && has_grids(card)))
    can = HALVES;
  if (can >= HALVES && !(z_asks.small.halves && z_asks.halves.on)) can = FOURS;
  return can >= FOURS && !z_asks.fours.on ? 0 : can;
}

static int open_card(void) {
  void *library = open_vulkan();
  if (!library) return 0;
#define LOOK(answer, name, ...) \
  if (!(name = (answer(VK_CALL *)(__VA_ARGS__))find_function(library, #name))) return 0;
  VULKAN(LOOK)
  uint32_t version = 0, family = 0;
  VkPhysicalDevice card = NULL;
  VkApplicationInfo program = {APPLICATION_INFO, .engine = "zeus", .api = VK_1_1};
  VkInstanceCreateInfo start = {INSTANCE_CREATE_INFO, .program = &program};
  if (vkEnumerateInstanceVersion(&version) || version < VK_1_1) return 0;
  if (vkCreateInstance(&start, NULL, &z_vk.instance)) return 0;
  if (!find_card(z_vk.instance, &card) || !find_queue(card, &family)) return 0;
  vkGetPhysicalDeviceMemoryProperties(card, &z_vk.memory);

  // An index out of an array then reads or writes nothing else. A card that
  // cannot do it is refused here.
  float first = 1;
  VkDeviceQueueCreateInfo queue = {DEVICE_QUEUE_CREATE_INFO, NULL, 0, family, 1, &first};
  VkDeviceCreateInfo device = {DEVICE_CREATE_INFO, .next = &z_asks.all, .queues = 1, .queue = &queue};
  const char *names[EXTENSIONS];
  device.extension_names = names;
  for (z_vk.can = abilities(card);; z_vk.can = 0) {
    z_asks.all.features = (VkPhysicalDeviceFeatures){.robust = 1};
    ask_for(z_vk.can), device.extensions = 0;
    for (int e = 0; e < EXTENSIONS; e++)
      if (z_extensions[e].can <= z_vk.can) names[device.extensions++] = z_extensions[e].name;
    if (!vkCreateDevice(card, &device, NULL, &z_vk.device)) break;
    if (!z_vk.can) return 0;
  }
  vkGetDeviceQueue(z_vk.device, family, 0, &z_vk.queue);

  // All the loops see the same: `u`, the flag, then the arrays.
  uint32_t most = z_vk.about.limits.stage_storages;
  if (most > z_vk.about.limits.set_storages) most = z_vk.about.limits.set_storages;
  for (int32_t i = 0; i < z_kernel_count; i++) {
    uint32_t count = (uint32_t)z_kernels[i].arrays;
    if (count < most && count <= USES / 2 && count > z_vk.arrays) z_vk.arrays = count;
  }
  uint32_t count = z_vk.arrays + 2;
  VkDescriptorSetLayoutBinding bindings[USES / 2 + 2];
  for (uint32_t i = 0; i < count; i++)
    bindings[i] = (VkDescriptorSetLayoutBinding){i, i ? A_STORAGE : A_UNIFORM, 1, IN_COMPUTE, NULL};
  VkHandle sets, pool, commands;
  VkDescriptorSetLayoutCreateInfo set = {DESCRIPTOR_SET_LAYOUT_CREATE_INFO, NULL, 0, count, bindings};
  if (vkCreateDescriptorSetLayout(z_vk.device, &set, NULL, &sets)) return 0;
  VkPipelineLayoutCreateInfo layout = {PIPELINE_LAYOUT_CREATE_INFO, .count = 1, .sets = &sets};
  VkDescriptorPoolSize sizes[] = {{A_UNIFORM, QUEUE}, {A_STORAGE, QUEUE * (count - 1)}};
  VkDescriptorPoolCreateInfo pools = {DESCRIPTOR_POOL_CREATE_INFO, NULL, 0, QUEUE, 2, sizes};
  if (vkCreatePipelineLayout(z_vk.device, &layout, NULL, &z_vk.layout) ||
      vkCreateDescriptorPool(z_vk.device, &pools, NULL, &pool))
    return 0;
  VkHandle same[QUEUE];
  for (int32_t i = 0; i < QUEUE; i++) same[i] = sets;
  VkDescriptorSetAllocateInfo each = {DESCRIPTOR_SET_ALLOCATE_INFO, NULL, pool, QUEUE, same};
  VkCommandPoolCreateInfo lists = {COMMAND_POOL_CREATE_INFO, NULL, AGAIN, family};
  if (vkAllocateDescriptorSets(z_vk.device, &each, z_vk.sets) ||
      vkCreateCommandPool(z_vk.device, &lists, NULL, &commands))
    return 0;
  VkCommandBufferAllocateInfo list = {COMMAND_BUFFER_ALLOCATE_INFO, NULL, commands, 0, 1};
  VkFenceCreateInfo fence = {FENCE_CREATE_INFO, NULL, 0};
  VkQueryPoolCreateInfo clock = {QUERY_POOL_CREATE_INFO, NULL, 0, 2, 2 * QUEUE, 0};
  if (z_vk.ticks && vkCreateQueryPool(z_vk.device, &clock, NULL, &z_vk.clock)) z_vk.clock = 0;
  int32_t words = 4;
  for (int32_t i = 0; i < z_kernel_count; i++)
    if (z_kernels[i].words > words) words = z_kernels[i].words;
  z_vk.wide = ((uint64_t)words * 4 + 255) & ~(uint64_t)255; // where any card lets one start
  for (int32_t i = 0; i < LISTS; i++)
    if (vkAllocateCommandBuffers(z_vk.device, &list, &z_vk.lists[i].todo) ||
        vkCreateFence(z_vk.device, &fence, NULL, &z_vk.lists[i].done))
      return 0;
  return buffer_here(&z_vk.flag, 4) && buffer_here(&z_vk.numbers, z_vk.wide * QUEUE);
}

// Gives the code of a loop to the card, which makes its own of it.
static int make(int32_t kernel, VkHandle *to) {
  const ZKernel *k = kernel_of(kernel);
  int which = kernel >= z_kernel_count                      ? WITH_GRIDS
              : z_vk.can >= HALVES && k->code[WITH_HALVES] ? WITH_HALVES
              : z_vk.can < FOURS && k->code[PLAIN]         ? PLAIN
                                                            : USUAL;
  if (!k->size[which] || (uint32_t)k->arrays > z_vk.arrays) return 0;
  if ((uint32_t)k->words * 4 > z_vk.about.limits.uniform_range) return 0;
  VkHandle module;
  VkShaderModuleCreateInfo code = {SHADER_MODULE_CREATE_INFO, NULL, 0, (size_t)k->size[which], k->code[which]};
  static const VkPipelineShaderStageRequiredSubgroupSizeCreateInfo lanes = {SUBGROUP_SIZE, NULL, LANES};
  if (vkCreateShaderModule(z_vk.device, &code, NULL, &module)) return 0;
  VkComputePipelineCreateInfo info = {
      .type = COMPUTE_PIPELINE_CREATE_INFO,
      .flags = BASE,
      .stage = {PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = IN_COMPUTE, .module = module, .name = "main"},
      .layout = z_vk.layout,
      .base_index = -1,
  };
  if (which == WITH_GRIDS) info.stage.next = &lanes, info.stage.flags = WHOLE_GROUPS;
  int bad = vkCreateComputePipelines(z_vk.device, 0, 1, &info, NULL, to);
  vkDestroyShaderModule(z_vk.device, module, NULL);
  return !bad;
}

// The loops, from the one that took the most time.
static void say_times(void) {
  fprintf(stderr, "at work: %.1f ms, between two loops: %.1f ms\n", z_vk.busy / 1e6, z_vk.idle / 1e6);
  for (;;) {
    ZMade *best = NULL;
    for (int32_t i = 0; i < 2 * z_kernel_count; i++)
      if (z_made[i].times && (!best || z_made[i].took > best->took)) best = &z_made[i];
    if (!best) return;
    int32_t k = (int32_t)(best - z_made);
    const char *how = k >= z_kernel_count ? ", with matrices" : "";
    fprintf(stderr, "%10.1f ms %7d times  %s%s\n", best->took / 1e6, best->times, kernel_of(k)->place, how);
    best->times = 0;
  }
}

// Before the program ends, or this library: the thread must not be at work then.
static void end_card(void) {
  atomic_store(&z_leaving, 1);
  if (z_opens) end_thread(z_opener);
  z_opens = 0;
#ifdef ZS_LIB
  // The process may go on, and load the library again. A loop that still runs in
  // another thread keeps the card.
  if (z_vk.device && !atomic_exchange(&z_taken, 1)) {
    for (int32_t i = 0; i < PLACES; i++) drop(&z_vk.held[i]);
    for (int32_t i = 0; i < USES; i++) drop(&z_vk.spare[i]);
    drop(&z_vk.numbers), drop(&z_vk.flag), drop(&z_vk.go), drop(&z_vk.come);
    vkDestroyDevice(z_vk.device, NULL);
    vkDestroyInstance(z_vk.instance, NULL);
    z_vk.lost = 1, z_vk.device = NULL;
  }
#endif
  if (z_says) {
    const char *name = *z_vk.about.name ? z_vk.about.name : "none";
    int refused = 0;
    for (int32_t i = 0; i < 2 * z_kernel_count; i++) refused += atomic_load(&z_made[i].made) == BAD;
    fprintf(stderr, "graphics card: %s, loops: %d, given back to the cores: %d", name, z_card.ran, z_card.given_back);
    if (refused) fprintf(stderr, ", refused: %d", refused);
    fputs("\n", stderr);
    if (z_times) say_times();
  }
  z_says = 0;
}

// What a thread does while the program starts.
static void *open_all(void *unused) {
  (void)unused;
  int good = open_card(), before = OPENING;
  // What the driver leaves for the end of the program comes after this.
  if (good) atexit(end_card);
  atomic_compare_exchange_strong(&z_open, &before, good ? OPEN_CARD : NO_CARD);
  for (int32_t i = 0; good && i < z_kernel_count && !atomic_load(&z_leaving);) {
    // The one that the program waits for, or the next one.
    int32_t k = atomic_load(&z_wanted);
    if (atomic_load(&z_made[k].made) != WAITS) k = i++;
    if (atomic_load(&z_made[k].made) != WAITS) continue;
    // First the one that multiplies matrices: the program goes on after the other.
    int32_t grid = k + z_kernel_count;
    if (z_vk.can >= GRIDS && z_kernels[k].code[WITH_GRIDS])
      atomic_store(&z_made[grid].made, make(grid, &z_made[grid].pipeline) ? GOOD : BAD);
    atomic_store(&z_made[k].made, make(k, &z_made[k].pipeline) ? GOOD : BAD);
  }
  return NULL;
}

static void forget_card(void) {
  atomic_store(&z_open, NO_CARD);
  z_opens = 0, z_says = 0;
  atomic_store(&z_left, 0);
}

// The program will have loops for the card: these.
void zs_card_start(const ZKernel *all, int32_t count) {
  int before = 0;
  if (atomic_load(&z_open) || !atomic_compare_exchange_strong(&z_open, &before, OPENING)) return;
  const char *asked = getenv("ZEUS_CARD");
  if (!asked) asked = "";
  z_says = strstr(asked, "say") != NULL;
  z_software = strstr(asked, "soft") != NULL;
  z_apart = strstr(asked, "apart") != NULL;
  z_plain = strstr(asked, "plain") != NULL;
  z_tiles = strstr(asked, "tiles") != NULL; // no matrices
  z_each = strstr(asked, "each") != NULL; // it waits for each loop
  z_times = strstr(asked, "time") != NULL;
  z_says |= z_times;
  z_waits = z_software || strstr(asked, "wait");
  z_kernels = all, z_kernel_count = count < KERNELS ? count : KERNELS;
  z_at_end = end_card;
  if (strstr(asked, "off")) {
    atomic_store(&z_open, NO_CARD);
    return;
  }
  watch_forks();
  lock(&z_hiring);
  z_opens = start_threads(&z_opener, 1, open_all, NULL);
  if (!z_opens) atomic_store(&z_open, NO_CARD);
  unlock(&z_hiring);
}

// The first loops wait for the card a moment, then the cores begin.
static int is_late(void) {
  static _Atomic int64_t until;
  int64_t now = nanoseconds(), none = 0;
  if (!atomic_load(&until)) atomic_compare_exchange_strong(&until, &none, now + (z_waits ? INT64_MAX / 2 : 1000000000));
  if (now > atomic_load(&until)) return 1;
  nap();
  return 0;
}
static int32_t has_card(void) {
  while (atomic_load(&z_open) == OPENING)
    if (is_late()) return 0;
  return atomic_load(&z_open) == OPEN_CARD && !z_vk.lost;
}
static int own_card(void) {
  if (z_mine) return 1;
  if (atomic_exchange(&z_taken, 1)) return 0;
  z_held = atomic_load(&z_left);
  return z_mine = 1;
}
static int32_t take_card(int32_t kernel) {
  int open = atomic_load(&z_open);
  if (!open || open == NO_CARD || kernel >= z_kernel_count || z_vk.lost) return 0;
  if (!own_card()) return 0;
  ZMade *made = &z_made[kernel];
  if (atomic_load(&made->made) == WAITS) {
    atomic_store(&z_wanted, kernel);
    while (atomic_load(&made->made) == WAITS && atomic_load(&z_open) != NO_CARD)
      if (is_late()) return 0;
  }
  return atomic_load(&made->made) == GOOD;
}
static void free_card(void) {
  if (!z_mine) return;
  atomic_store(&z_left, z_held);
  z_mine = z_held = 0;
  atomic_store(&z_taken, 0);
}
// Before a call that uses what the library keeps: some of it may only be there.
// Another call can have the card, for its own loops.
static void find_kept(void) {
  while (atomic_load(&z_left) && !own_card()) nap();
}

// ---- a loop ----------------------------------------------------------------

// All the cores copy a large array.
enum { PIECE = 1 << 16, MANY = 1 << 22 };
static void carry_pieces(void **env, ZArena *a, int64_t first, int64_t last) {
  (void)a;
  size_t at = (size_t)first * PIECE, end = (size_t)(last + 1) * PIECE, size = *(size_t *)env[2];
  memcpy((char *)env[0] + at, (char *)env[1] + at, (end < size ? end : size) - at);
}
static void carry(void *to, const void *from, size_t size) {
  void *env[] = {to, (void *)from, &size};
  if (size < MANY) memcpy(to, from, size);
  else zs_parallel(carry_pieces, env, 0, (int64_t)((size - 1) / PIECE + 1), 0);
}

// What comes after sees all that was written before. The cores do only when they
// are asked for: what is in the caches of the card then has to leave them.
static void then(int host) {
  VkMemoryBarrier all = {MEMORY_BARRIER, NULL, LOOP_WRITES, LOOP_READS | LOOP_WRITES};
  uint32_t steps = AT_COMPUTE | AT_COPY, after = steps;
  if (host) all.to = HOST_READS, after = AT_HOST;
  else z_vk.step++;
  vkCmdPipelineBarrier(z_vk.todo, steps, after, 0, 1, &all, 0, NULL, 0, NULL);
}
// The next loop goes in the list that is being written, or starts one. It may run
// beside those before when it is `free`.
static int begin(int free) {
  VkCommandBufferBeginInfo info = {COMMAND_BUFFER_BEGIN_INFO, NULL, ONCE, NULL};
  if (!z_vk.todo) {
    z_vk.lists[z_vk.list].loops = 0, z_vk.lists[z_vk.list].takes = 0, z_vk.nth++;
    if (vkBeginCommandBuffer(z_vk.lists[z_vk.list].todo, &info)) return 0;
    z_vk.todo = z_vk.lists[z_vk.list].todo;
  }
  z_vk.slot = z_vk.list * EACH + z_vk.lists[z_vk.list].loops++;
  // To look at the clock takes a while too: a loop is timed a few times, then
  // now and then.
  uint32_t nth = z_vk.kernel >= 0 ? z_made[z_vk.kernel].runs++ : 0;
  z_vk.of[z_vk.slot] = z_vk.kernel, z_vk.groups[z_vk.slot] = 0;
  if (z_vk.kernel >= 0) z_vk.sizes[z_vk.slot] = z_made[z_vk.kernel].size;
  z_vk.timed[z_vk.slot] = z_vk.clock && (z_times || nth < 8 || nth % 256 == 0);
  if (!free || z_vk.timed[z_vk.slot]) then(0); // it is alone when it is timed
  if (z_vk.timed[z_vk.slot]) {
    vkCmdResetQueryPool(z_vk.todo, z_vk.clock, 2 * (uint32_t)z_vk.slot, 2);
    vkCmdWriteTimestamp(z_vk.todo, AT_END, z_vk.clock, 2 * (uint32_t)z_vk.slot);
  }
  return 1;
}
// All that this loop does is in the list.
static void end(double takes) {
  if (z_vk.timed[z_vk.slot]) vkCmdWriteTimestamp(z_vk.todo, AT_END, z_vk.clock, 2 * (uint32_t)z_vk.slot + 1);
  z_vk.lists[z_vk.list].takes += takes;
}
static void move(const ZRoom *from, uint64_t at, ZRoom *to, uint64_t there, uint64_t size) {
  to->wrote = z_vk.step;
  VkBufferCopy one = {at, there, size};
  vkCmdCopyBuffer(z_vk.todo, from->buffer, to->buffer, 1, &one);
}
// A group took this long. A new size has no pace yet: a loop of the size that was
// there before says nothing of it.
static void learn(ZPace *p, double pace, int first) {
  if (pace > 0 && (first || p->pace > 0)) p->pace = pace > p->pace ? pace : (p->pace + pace) / 2;
}
// How long did each loop of a list take?
static void look_at_clock(int32_t list) {
  for (int32_t slot = list * EACH; slot < list * EACH + z_vk.lists[list].loops; slot++) {
    uint64_t at[2];
    if (!z_vk.timed[slot] || vkGetQueryPoolResults(z_vk.device, z_vk.clock, 2 * (uint32_t)slot, 2, 16, at, 8, 1)) continue;
    double from = (double)at[0] * z_vk.about.limits.tick, to = (double)at[1] * z_vk.about.limits.tick;
    if (z_vk.last > 0 && from > z_vk.last) z_vk.idle += from - z_vk.last;
    z_vk.last = to, z_vk.busy += to - from;
    if (z_vk.of[slot] < 0) continue;
    ZMade *made = &z_made[z_vk.of[slot]];
    made->took += to - from, made->times++;
    if (z_vk.groups[slot] > 0) learn(&made->of[z_vk.sizes[slot]], (to - from) / z_vk.groups[slot], 0);
  }
}
// Waits for the end of the first list that the card has.
static int wait_one(void) {
  int32_t first = (z_vk.list - z_vk.sent + LISTS) % LISTS;
  VkHandle done = z_vk.lists[first].done;
  // It takes a while to wake up: a short loop is over before.
  int64_t until = nanoseconds() + 200000;
  int state;
  while ((state = vkGetFenceStatus(z_vk.device, done)) == 1 && nanoseconds() < until) breathe();
  if (state == 1) state = vkWaitForFences(z_vk.device, 1, &done, 1, UINT64_MAX);
  if (state || vkResetFences(z_vk.device, 1, &done)) return z_vk.lost = 1, 0;
  look_at_clock(first);
  z_vk.sent--;
  return 1;
}
// Gives the list to the card, and has another one to write.
static int send(void) {
  if (!z_vk.todo) return 1;
  VkSubmitInfo info = {SUBMIT_INFO, .count = 1, .commands = &z_vk.todo};
  int64_t start = nanoseconds();
  if (vkEndCommandBuffer(z_vk.todo) || vkQueueSubmit(z_vk.queue, 1, &info, z_vk.lists[z_vk.list].done))
    return z_vk.lost = 1, 0;
  z_vk.cost = (z_vk.cost + (double)(nanoseconds() - start)) / 2;
  z_vk.todo = NULL, z_vk.list = (z_vk.list + 1) % LISTS;
  return ++z_vk.sent < LISTS || wait_one();
}
static int wait_all(void) {
  if (z_vk.lost || !send()) return 0;
  while (z_vk.sent)
    if (!wait_one()) return 0;
  return 1;
}
// Waits for the loops that use this memory.
static int wait_for(const ZRoom *r) {
  if (z_vk.todo && r->last == z_vk.nth && !send()) return 0;
  while (z_vk.sent && r->last > z_vk.nth - (uint32_t)z_vk.sent - (z_vk.todo ? 1 : 0))
    if (!wait_one()) return 0;
  return !z_vk.lost;
}
// Does the loop, and waits for the end of it.
static int finish(void) {
  end(0);
  then(1);
  return wait_all();
}
// How many nanoseconds the card still has to do, at most.
static double left(void) {
  double all = z_vk.todo ? z_vk.lists[z_vk.list].takes : 0;
  for (int32_t i = 1; i <= z_vk.sent; i++) all += z_vk.lists[(z_vk.list - i + LISTS) % LISTS].takes;
  return all;
}
enum { LONGEST = 40000000 }; // the most that a part of a loop takes, in nanoseconds
// Does the loop after those that are there, and does not wait. A list goes when
// it is long, or when the card has nothing else to do and it is worth the trip.
static int go_on(double takes) {
  end(takes);
  while (z_vk.sent && left() > 2 * LONGEST)
    if (!wait_one()) return 0;
  double all = z_vk.lists[z_vk.list].takes;
  int full = z_vk.lists[z_vk.list].loops == EACH || all > LONGEST / 8;
  int idle = !z_vk.sent || !vkGetFenceStatus(z_vk.device, z_vk.lists[(z_vk.list - 1 + LISTS) % LISTS].done);
  return full || (idle && all > 2 * z_vk.cost) ? send() : 1;
}

static uint32_t over(uint32_t a, uint32_t b) { return a / b + (a % b != 0); }

// The groups of a loop, in two numbers: no card takes more than 65535 in one.
static int groups_of(int32_t kernel, uint32_t size[2]) {
  const ZKernel *k = kernel_of(kernel);
  uint32_t *u = z_card.numbers;
  if (k->tile) {
    size[0] = over(u[4], SIDE * (uint32_t)k->tile), size[1] = over(u[1], SIDE * (uint32_t)k->tile);
    // Tables go one below the other.
    if (u[2] && size[1] > 65535 / u[2]) return 0;
    if (u[2]) size[1] *= u[2];
  } else {
    uint32_t groups = over(u[1], GROUP);
    size[0] = groups < 65535 ? groups : 65535, size[1] = over(groups, 65535);
    u[2] = size[0] * GROUP;
  }
  return size[0] <= 65535 && size[1] <= 65535;
}

// Does the time of a group say something of this loop? It has loops inside, and
// their ends are among its numbers: none may be twice what it was. Those come
// after the turns, and before the length of each array.
static int is_known(int32_t kernel) {
  const ZKernel *k = kernel_of(kernel);
  ZMade *made = &z_made[kernel];
  const uint32_t *now = z_card.numbers + 5;
  int32_t count = k->words - 5 - k->arrays;
  if (count > SCALARS) return 0;
  for (int32_t n = 0; n < SIZES; n++) {
    int good = made->of[n].pace > 0;
    for (int32_t i = 0; good && i < count; i++) good = (int32_t)now[i] <= 0 || now[i] / 2 <= made->of[n].with[i];
    if (good) return made->size = n, 1;
  }
  made->size = made->next, made->next = (made->next + 1) % SIZES;
  ZPace *p = &made->of[made->size];
  for (int32_t i = 0; i < count; i++) p->with[i] = (int32_t)now[i] <= 0 ? 0 : now[i];
  p->pace = 0;
  return 0;
}

static void run(int32_t kernel, VkHandle set, const uint32_t at[2], const uint32_t size[2]) {
  vkCmdBindPipeline(z_vk.todo, 1, z_made[kernel].pipeline);
  vkCmdBindDescriptorSets(z_vk.todo, 1, z_vk.layout, 0, 1, &set, 0, NULL);
  vkCmdDispatchBase(z_vk.todo, at[0], at[1], 0, size[0], size[1], 1);
}

// The turns in groups, and the groups in parts of less than a twentieth of a
// second: the screen may need the card, and the system stops what is longer
// than a few seconds. `last` goes with the last part.
static int turns(int32_t kernel, const uint32_t size[2], void (*last)(void)) {
  ZPace *made = &z_made[kernel].of[z_made[kernel].size];
  uint32_t *flag = (uint32_t *)z_vk.flag.seen;
  VkHandle set = z_vk.sets[z_vk.slot]; // all the parts have the same
  *flag = 0;
  int along = size[1] > 1; // which of the two is cut
  uint32_t all = size[along], across = size[!along];
  if (!all || !across) return last(), finish(); // the arrays still go there
  for (uint32_t from = 0; from < all;) {
    double most = made->pace > 0 ? (double)LONGEST / made->pace / across : over(all, 64);
    uint32_t count = all - from;
    if (most < count) count = most < 1 ? 1 : (uint32_t)most;
    uint32_t at[2] = {0, 0}, part[2] = {size[0], size[1]};
    at[along] = from, part[along] = count;
    if (from && !begin(0)) return 0;
    run(kernel, set, at, part);
    from += count;
    if (from == all) last();
    int64_t start = nanoseconds();
    if (!finish()) return 0;
    learn(made, (double)(nanoseconds() - start) / count / across, 1);
    if (*(volatile uint32_t *)flag) return 0;
  }
  return 1;
}

static ZThere *use(int32_t i, ZRoom **there, uint64_t *size) {
  int32_t place = z_card.uses[i][0];
  *there = &z_vk.held[place];
  *size = (z_card.places[place].size + 3) & ~(uint64_t)3; // a copy is a number of words
  return &z_card.places[place];
}

// The arrays that come back in one go, after one another.
static void take_back(void) {
  then(0);
  uint64_t at = 0, size;
  ZRoom *there;
  for (int32_t i = 0; i < z_card.count; i++) {
    use(i, &there, &size);
    if (!(z_card.uses[i][1] & BRING) || !size || there->cached) continue;
    move(there, 0, &z_vk.come, at, size);
    at += size;
  }
}

static int32_t ask(int32_t kernel) {
  if (z_vk.lost || atomic_load(&z_open) != OPEN_CARD) return 0;
  // Matrices, when some of them are full.
  int32_t grid = kernel + z_kernel_count;
  const uint32_t *u = z_card.numbers;
  if (kernel >= 0 && atomic_load(&z_made[grid].made) == GOOD && u[1] >= GRID && u[4] >= GRID) kernel = grid;
  z_vk.kernel = kernel;
  uint64_t goes = 0, comes = 0, size;
  // Does the program go on without waiting for the loop? It has to be one whose
  // time is known, and which takes little of it.
  uint32_t groups[2];
  if (kernel >= 0 && !groups_of(kernel, groups)) return 0;
  double takes = kernel >= 0 && is_known(kernel) ? z_made[kernel].of[z_made[kernel].size].pace * groups[0] * groups[1] : 0;
  int known = z_card.sure && !z_each && takes > 0 && takes < LONGEST, leaves = known;
  // Does it need what the loops since the last wait write, or write what they
  // need? If not, the card can run it beside them.
  int free = known;
  ZRoom *there;
  // The arrays that no loop uses any more leave their memory when it is a lot.
  uint64_t unused = 0;
  for (int32_t i = 0; i < z_there; i++) unused += z_card.places[i].at ? 0 : z_vk.held[i].size;
  for (int32_t i = 0; i < z_there && unused > 256 << 20; i++)
    if (!z_card.places[i].at) drop(&z_vk.held[i]);
  for (int32_t i = 0; i < z_card.count; i++) {
    int32_t how = z_card.uses[i][1];
    use(i, &there, &size);
    if (size > z_vk.about.limits.storage_range) return 0;
    if (how & SEND && !buffer_there(there, size)) return 0;
    if (how & SAVE && !buffer_there(&z_vk.spare[i], size)) return 0;
    free &= there->wrote != z_vk.step && !(how & WRITE && there->read == z_vk.step);
    if (how & SEND && !(how & BLANK)) {
      if (!there->seen) goes += size;
      // A loop may still use what was there before.
      if (!wait_for(there->seen ? there : &z_vk.go)) return 0;
    }
    if (how & BRING && !there->cached) comes += size;
    if (how & BRING) leaves = 0;
  }
  // What is there from before would count in the time of this one.
  if (kernel >= 0 && !known && !wait_all()) return 0;
  if ((goes && !buffer_here(&z_vk.go, goes)) || (comes && !buffer_here(&z_vk.come, comes)) || !begin(free && !goes)) return 0;

  // What the loop needs, and what it may spoil.
  VkDescriptorBufferInfo seen[USES / 2 + 2] = {
      {z_vk.numbers.buffer, z_vk.wide * (uint64_t)z_vk.slot, z_vk.wide}, {z_vk.flag.buffer, 0, 4}};
  VkWriteDescriptorSet sets[USES / 2 + 2];
  if (goes) z_vk.go.last = z_vk.nth;
  goes = 0;
  for (int32_t i = 0; i < z_card.count; i++) {
    int32_t how = z_card.uses[i][1];
    const ZThere *p = use(i, &there, &size);
    there->last = z_vk.nth;
    if (how & SEND && !(how & BLANK) && size) {
      carry(there->seen ? there->seen : z_vk.go.seen + goes, (const char *)p->at, p->size);
      if (!there->seen) move(&z_vk.go, goes, there, 0, size), goes += size;
    }
    if (how & SAVE) move(there, 0, &z_vk.spare[i], 0, size);
    if (kernel >= 0) seen[i + 2] = (VkDescriptorBufferInfo){there->buffer, 0, size ? size : 4};
  }
  int good;
  if (kernel < 0) {
    take_back();
    good = finish();
  } else {
    if (goes || z_card.sure == 0) then(0); // after the copies
    for (int32_t i = 0; i < z_card.count; i++) {
      int32_t how = z_card.uses[i][1];
      use(i, &there, &size);
      if (how & WRITE) there->wrote = z_vk.step;
      else there->read = z_vk.step;
    }
    uint32_t count = (uint32_t)z_card.count + 2;
    for (uint32_t i = 0; i < count; i++) {
      sets[i] = (VkWriteDescriptorSet){WRITE_DESCRIPTOR_SET, .set = z_vk.sets[z_vk.slot], .binding = i, .count = 1};
      sets[i].kind = i ? A_STORAGE : A_UNIFORM, sets[i].buffers = &seen[i];
    }
    vkUpdateDescriptorSets(z_vk.device, count, sets, 0, NULL);
    const uint32_t none[2] = {0, 0};
    memcpy(z_vk.numbers.seen + z_vk.wide * (uint64_t)z_vk.slot, z_card.numbers, (size_t)kernel_of(kernel)->words * 4);
    z_vk.groups[z_vk.slot] = known ? (double)groups[0] * groups[1] : 0;
    if (known) run(kernel, z_vk.sets[z_vk.slot], none, groups);
    if (known && !leaves) take_back();
    good = leaves ? go_on(takes) : known ? finish() : turns(kernel, groups, take_back);
  }
  if (z_vk.lost) return 0;
  int undo = 0;
  comes = 0;
  for (int32_t i = 0; i < z_card.count; i++) {
    int32_t how = z_card.uses[i][1];
    const ZThere *p = use(i, &there, &size);
    if (!good && how & SAVE) {
      if (!undo++ && !begin(0)) return 0;
      move(&z_vk.spare[i], 0, there, 0, size);
    }
    if (!good || !(how & BRING) || !size) continue;
    carry((char *)p->at, there->cached ? there->seen : z_vk.come.seen + comes, p->size);
    if (!there->cached) comes += size;
  }
  if (undo) finish();
  return good;
}
